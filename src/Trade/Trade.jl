module Trade

using JSON, Dates, DataFrames
import ProtoBuf as PB
using Base.Threads: Atomic, atomic_xchg!

using ..Constant
using ..Config
using ..Client
using ..Errors
using ..TradePush
using ..TradeProtocol
using ..USProtocol
using ..Utils:
    construct, to_china_time, safeparse, normalize_symbol, symbol_to_counter_id, Dec64
using ..Commands:
    AbstractCommand, HttpGetCmd, HttpPostCmd, HttpPutCmd, HttpDeleteCmd, DisconnectCmd

import ..disconnect!

# --- Public API ---
export TradeContext,
    subscribe,
    unsubscribe,
    history_executions,
    today_executions,
    all_executions,
    history_orders,
    today_orders,
    replace_order,
    submit_order,
    submit_multileg,
    cancel_order,
    account_balance,
    cash_flow,
    fund_positions,
    stock_positions,
    margin_ratio,
    risk_assessment,
    order_detail,
    estimate_max_purchase_quantity,
    us_query_orders,
    us_order_detail,
    us_asset_overview,
    us_cash_and_buy_power,
    us_available_holding,
    us_transaction_history,
    us_exchange_rates,
    us_realized_pl,
    set_on_order_changed

# Trade-specific commands for WebSocket subscription
struct SubscribeCmd <: AbstractCommand
    topics::Vector{String}
    resp_ch::Channel{Any}
end

struct UnsubscribeCmd <: AbstractCommand
    topics::Vector{String}
    resp_ch::Channel{Any}
end

"""
    InnerTradeContext

Internal, mutable worker state owned by [`TradeContext`](@ref). The background
`run_trade_loop` task operates directly on this object. It is `mutable` because
the connection, `session_id`, the background task, and the runtime caches are
created or replaced after construction.

This type is private to the `Trade` module — nothing outside it should reach for
`inner` or rebind it. Do not hold the outer `TradeContext` from inside a
background task; these tasks retain only this object, so the outer handle stays
collectable and its finalizer can signal the loop to stop.
"""
mutable struct InnerTradeContext
    config::Config.Settings
    ws_client::Union{Client.WSClient,Nothing}
    command_ch::Channel{AbstractCommand}
    shutdown::Atomic{Bool}
    background_task::Union{Task,Nothing}
    callbacks::Callbacks
    subscriptions::Set{String}
end

@doc """
    TradeContext

Public handle to a trade SDK session.

The session's mutable state lives in the internal [`InnerTradeContext`](@ref)
(`ctx.inner`); this handle only ever routes to that single shared `inner`
reference. The handle is a `mutable struct` not because users mutate it — they
never do, and `inner` is private — but because Julia requires a mutable object to
attach a finalizer, which is what implements the automatic cleanup when the last
reference to the handle is dropped.

Keep this outer/inner split. The background `run_trade_loop` task retains only
`inner`, never the outer `TradeContext`, so the handle is not pinned by it and can
be collected once the last user reference goes away. Do not rebind `ctx.inner`,
and do not fold the state fields into `TradeContext`.
"""
mutable struct TradeContext
    inner::InnerTradeContext
end

const REQUEST_WAIT_TIMEOUT = Client.REQUEST_TIMEOUT + 5.0
const SHUTDOWN_WAIT_TIMEOUT = 5.0
const MAX_RECONNECT_BACKOFF = 30.0

@inline _is_shutdown(inner::InnerTradeContext) = inner.shutdown[]

function _sleep_or_shutdown(inner::InnerTradeContext, seconds::Real)
    deadline = time() + max(Float64(seconds), 0.0)
    while !_is_shutdown(inner)
        remaining = deadline - time()
        remaining <= 0 && return true
        sleep(min(remaining, 0.05))
    end
    return false
end

function _request_shutdown!(inner::InnerTradeContext)
    atomic_xchg!(inner.shutdown, true)
    isopen(inner.command_ch) && close(inner.command_ch)
    if !isnothing(inner.ws_client)
        Client.shutdown!(inner.ws_client)
    end
    return
end

function _wait_for_task(task::Union{Task,Nothing}, name::AbstractString)
    (isnothing(task) || istaskdone(task)) && return
    status = timedwait(() -> istaskdone(task), SHUTDOWN_WAIT_TIMEOUT; pollint = 0.01)
    status === :timed_out && @warn "$name did not stop within $SHUTDOWN_WAIT_TIMEOUT seconds"
    return
end

function _finalize_trade_context!(ctx::TradeContext)
    try
        inner = ctx.inner
        atomic_xchg!(inner.shutdown, true)
        isopen(inner.command_ch) && close(inner.command_ch)
        ws = inner.ws_client
        # Defer WSClient shutdown (logging, lock acquisition, task interrupts)
        # outside the finalizer so GC never triggers a task switch.
        isnothing(ws) || @async try
            Client.shutdown!(ws)
        catch
        end
    catch
        # Finalizers must never surface exceptions during GC or process exit.
    end
    return
end

function _is_reconnectable_ws_error(e)
    e isa EOFError && return true
    e isa LongBridgeError && return occursin("WebSocket", e.message) || e.code == 408
    e isa ArgumentError && return occursin("WebSocket", sprint(showerror, e))
    return false
end

function _submit_command!(ctx::TradeContext, cmd::AbstractCommand)
    inner = ctx.inner
    task = inner.background_task
    if _is_shutdown(inner) || isnothing(task) || istaskdone(task) || !isopen(inner.command_ch)
        throw(LongBridgeError(500, "Trade background task is not running"))
    end

    try
        put!(inner.command_ch, cmd)
    catch e
        if e isa InvalidStateException
            throw(LongBridgeError(500, "Trade command channel is closed"))
        end
        rethrow(e)
    end
end

function _take_task_response!(ch::Channel, context_name::AbstractString)
    timer = Timer(REQUEST_WAIT_TIMEOUT) do _
        isopen(ch) && close(ch)
    end

    try
        return take!(ch)
    catch e
        if e isa InvalidStateException
            throw(
                LongBridgeError(
                    408,
                    "$context_name request timed out waiting for background task",
                ),
            )
        end
        rethrow(e)
    finally
        close(timer)
    end
end

function _resubscribe_trade!(inner::InnerTradeContext)
    (_is_shutdown(inner) || isempty(inner.subscriptions)) && return

    @info "Resubscribing to trade topics..."
    try
        req = TradeProtocol.Sub(collect(inner.subscriptions))
        io_buf = IOBuffer()
        encoder = PB.ProtoEncoder(io_buf)
        PB.encode(encoder, req)
        Client.ws_request(
            inner.ws_client,
            UInt8(TradeProtocol.Command.CMD_SUB),
            take!(io_buf),
        )
    catch e
        _is_shutdown(inner) ||
            @error "Failed to resubscribe to trade topics" exception=(e, catch_backtrace())
    end
end

function run_trade_loop(inner::InnerTradeContext)
    should_run = true
    reconnect_attempts = 0

    while should_run && !_is_shutdown(inner)
        try
            ws = Client.WSClient(inner.config.trade_ws_url, inner.config, inner.shutdown)
            inner.ws_client = ws
            ws.on_push =
                (cmd, body) -> begin
                    command = Command.T(cmd)
                    if command == Command.CMD_NOTIFY
                        n = PB.decode(PB.ProtoDecoder(IOBuffer(body)), Notification)
                        handle_push_event!(inner.callbacks, n)
                    else
                        @warn "Unknown trade push command" cmd = cmd
                    end
                end
            ws.on_reconnect = () -> _resubscribe_trade!(inner)
            ws.auth_data = Client.create_auth_request(inner.config)
            connected = Client.connect!(ws)
            (_is_shutdown(inner) || !connected) && break
            reconnect_attempts = 0

            # Resubscribe to all topics after successful reconnection
            _resubscribe_trade!(inner)

            while !_is_shutdown(inner)
                cmd = take!(inner.command_ch)
                _is_shutdown(inner) && break
                reconnect_needed = handle_command(inner, cmd)
                if cmd isa DisconnectCmd
                    should_run = false
                    break
                elseif reconnect_needed
                    @warn "Trade WebSocket command failed; reconnecting before processing more commands"
                    if !isnothing(inner.ws_client)
                        Client.disconnect!(inner.ws_client)
                        inner.ws_client = nothing
                    end
                    break
                end
            end
        catch e
            if _is_shutdown(inner) || e isa InterruptException
                should_run = false
            elseif e isa InvalidStateException && e.state == :closed
                should_run = false
            elseif _is_reconnectable_ws_error(e)
                reconnect_attempts += 1
                backoff = min(2.0^min(reconnect_attempts, 5), MAX_RECONNECT_BACKOFF)
                if !isnothing(inner.ws_client)
                    Client.disconnect!(inner.ws_client)
                    inner.ws_client = nothing
                end
                @warn "Trade connection failed; retrying in $backoff seconds" exception=(
                    e,
                    catch_backtrace(),
                )
                _sleep_or_shutdown(inner, backoff) || (should_run = false)
            else
                @error "Trade background task failed" exception = (e, catch_backtrace())
                should_run = false
            end
        finally
            if !isnothing(inner.ws_client)
                if _is_shutdown(inner)
                    Client.shutdown!(inner.ws_client)
                else
                    Client.disconnect!(inner.ws_client)
                end
                inner.ws_client = nothing
            end
        end
    end
    isopen(inner.command_ch) && close(inner.command_ch)
end

function handle_command(inner::InnerTradeContext, cmd::AbstractCommand)
    reconnect_needed = false
    resp = try
        if cmd isa DisconnectCmd
            nothing
        elseif cmd isa SubscribeCmd
            req = TradeProtocol.Sub(cmd.topics)
            io_buf = IOBuffer()
            encoder = PB.ProtoEncoder(io_buf)
            PB.encode(encoder, req)
            resp_body = Client.ws_request(
                inner.ws_client,
                UInt8(TradeProtocol.Command.CMD_SUB),
                take!(io_buf),
            )
            decoder = PB.ProtoDecoder(IOBuffer(resp_body))
            PB.decode(decoder, SubResponse)
        elseif cmd isa UnsubscribeCmd
            req = TradeProtocol.Unsub(cmd.topics)
            io_buf = IOBuffer()
            encoder = PB.ProtoEncoder(io_buf)
            PB.encode(encoder, req)
            resp_body = Client.ws_request(
                inner.ws_client,
                UInt8(TradeProtocol.Command.CMD_UNSUB),
                take!(io_buf),
            )
            decoder = PB.ProtoDecoder(IOBuffer(resp_body))
            PB.decode(decoder, UnsubResponse)
        elseif cmd isa HttpGetCmd
            ApiResponse(Client.http_get(inner.config, cmd.path; params = cmd.params, dc_region = cmd.dc_region))
        elseif cmd isa HttpPostCmd
            ApiResponse(Client.http_post(inner.config, cmd.path; body = cmd.body))
        elseif cmd isa HttpPutCmd
            ApiResponse(Client.http_put(inner.config, cmd.path; body = cmd.body))
        elseif cmd isa HttpDeleteCmd
            ApiResponse(Client.http_delete(inner.config, cmd.path; params = cmd.params))
        end
    catch e
        reconnect_needed =
            (cmd isa SubscribeCmd || cmd isa UnsubscribeCmd) &&
            _is_reconnectable_ws_error(e)
        @error "Failed to handle command" command = typeof(cmd) exception =
            (e, catch_backtrace())
        e
    end

    if !(cmd isa DisconnectCmd) && isopen(cmd.resp_ch)
        put!(cmd.resp_ch, resp)
    end
    return reconnect_needed
end

function _build_trade_context(config::Config.Settings; start_tasks::Bool = true)
    command_ch = Channel{AbstractCommand}(32)
    shutdown = Atomic{Bool}(false)

    inner = InnerTradeContext(
        config,
        nothing,
        command_ch,
        shutdown,
        nothing,
        Callbacks(),
        Set{String}(),
    )
    ctx = TradeContext(inner)
    finalizer(_finalize_trade_context!, ctx)

    if start_tasks
        inner.background_task = errormonitor(@async run_trade_loop(inner))
    end

    return ctx
end

TradeContext(config::Config.Settings) = _build_trade_context(config)


# Type-stable specializations: each command produces a known concrete
# response type, so we assert it after `take!` and let the compiler
# propagate the type to call-site field accesses.
function request(ctx::TradeContext, cmd::SubscribeCmd)
    _submit_command!(ctx, cmd)
    resp = _take_task_response!(cmd.resp_ch, "Trade")
    resp isa Exception && throw(resp)
    return resp::SubResponse
end

function request(ctx::TradeContext, cmd::UnsubscribeCmd)
    _submit_command!(ctx, cmd)
    resp = _take_task_response!(cmd.resp_ch, "Trade")
    resp isa Exception && throw(resp)
    return resp::UnsubResponse
end

function request(
    ctx::TradeContext,
    cmd::Union{HttpGetCmd,HttpPostCmd,HttpPutCmd,HttpDeleteCmd},
)
    _submit_command!(ctx, cmd)
    resp = _take_task_response!(cmd.resp_ch, "Trade")
    resp isa Exception && throw(resp)
    return resp::ApiResponse
end

# Defensive fallback (shouldn't be hit in practice; kept for safety).
function request(ctx::TradeContext, cmd::AbstractCommand)
    _submit_command!(ctx, cmd)
    resp = _take_task_response!(cmd.resp_ch, "Trade")
    resp isa Exception && throw(resp)
    return resp
end

function to_dict(opts)
    d = Dict{String,Any}()
    for name in fieldnames(typeof(opts))
        name === :clear_delayed_until && continue # encoded as delayed_until=1 below
        val = getfield(opts, name)
        if !isnothing(val)
            key = string(name)
            if name === :delayed_until
                d[key] = _delayed_until_timestamp(val)
            elseif name === :symbol && val isa AbstractString
                # 交易 / 资产接口的 HK 代码不带 App 显示的前导零：`00700.HK` 按原样
                # 发出时 `/v1/asset/stock` 会返回 200 但没有持仓，看起来像空账户而
                # 不是参数错误，所以出站前统一规范成 `700.HK`（其他市场原样）。
                d[key] = normalize_symbol(val)
            elseif val isa Union{SubmitAttachedParams,ReplaceAttachedParams}
                d[key] = to_dict(val)
            elseif val isa Date || val isa DateTime
                d[key] = string(round(Int, datetime2unix(DateTime(val))))
            elseif val isa Vector && !isempty(val)
                # Coerce to homogeneous Vector{String} to avoid Union widening
                # from the previous broad comprehension.
                d[key] = String[v isa Enum ? string(Int(v)) : string(v) for v in val]
            elseif val isa OutsideRTH.T
                d[key] = _outside_rth_str(val)
            elseif val isa Enum
                d[key] = Int(val)
            else
                d[key] = val
            end
        end
    end
    if opts isa ReplaceOrderOptions && opts.clear_delayed_until
        d["delayed_until"] = 1
    end
    d
end

# Nested attached parameters use upstream string enums/decimals, unlike the
# legacy top-level order serializer. Integers and booleans stay JSON primitives.
function to_dict(opts::Union{SubmitAttachedParams,ReplaceAttachedParams})
    d = Dict{String,Any}()
    for name in fieldnames(typeof(opts))
        val = getfield(opts, name)
        isnothing(val) && continue
        d[string(name)] = val isa AttachedOrderType.T ? TradeProtocol._attached_order_type_str(val) :
            val isa OutsideRTH.T ? _outside_rth_str(val) :
            val isa Enum || val isa Dec64 ? string(val) : val
    end
    return d
end

# 0 = no condition, 1 = clear. Never let an early date silently submit a regular
# order: clamp to 2, which the server rejects as a past time (same as upstream).
_delayed_until_timestamp(value::DateTime) = max(2, floor(Int64, datetime2unix(value)))

# Be lenient only for the newly introduced field. Keep the existing response
# timestamp convention (UTC+8), and reject values outside upstream's year range.
function _parse_delayed_until(value)
    value isa Bool && return nothing
    ts = value isa Integer ? value :
         value isa AbstractString ? tryparse(Int64, value) : nothing
    (isnothing(ts) || !(0 < ts <= 253402300799)) && return nothing
    return to_china_time(ts)
end

_outside_rth_str(value::OutsideRTH.T) =
    value === OutsideRTH.RTH_ONLY ? "RTH_ONLY" :
    value === OutsideRTH.ANY_TIME ? "ANY_TIME" :
    value === OutsideRTH.OVERNIGHT ? "OVERNIGHT" :
    value === OutsideRTH.OptionPreMarket ? "OPTION_PRE_MARKET" : "UNKNOWN"

# Helper: parse optional timestamp
_parse_optional_time(v) = (isempty(v) || v == "0") ? nothing : to_china_time(v)

# Helper: parse order data from API response
function _parse_order_data(o)
    d = Dict{String,Any}(String(k) => v for (k, v) in o)
    d["quantity"] = safeparse(Int64, d["quantity"])
    d["executed_quantity"] = safeparse(Int64, d["executed_quantity"])
    d["price"] = safeparse(Float64, d["price"])
    d["executed_price"] = safeparse(Float64, d["executed_price"])
    d["submitted_at"] = to_china_time(d["submitted_at"])
    d["updated_at"] = _parse_optional_time(d["updated_at"])
    d["trigger_at"] = _parse_optional_time(d["trigger_at"])
    d["expire_date"] = isempty(d["expire_date"]) ? nothing : Date(d["expire_date"])
    d["last_done"] = safeparse(Float64, d["last_done"])
    d["trigger_price"] = safeparse(Float64, d["trigger_price"])
    d["trailing_amount"] = safeparse(Float64, d["trailing_amount"])
    d["trailing_percent"] = safeparse(Float64, d["trailing_percent"])
    d["limit_offset"] = safeparse(Float64, d["limit_offset"])
    d["multi_leg"] = _parse_multi_leg(get(d, "multi_leg", nothing))
    d["delayed_until"] = _parse_delayed_until(get(d, "delayed_until", nothing))
    d["attached_orders"] = something(get(d, "attached_orders", nothing), [])
    return d
end

# 预处理组合订单的 multi_leg 块，使其可被 JSON.jl 直接构造成 MultiLegInfo：
# 腿的 ratio_quantity/strike_price 转数字（空→nothing），expire_date 从
# yyyymmdd 转 ISO 日期串。空/缺失整体返回 nothing。
function _parse_multi_leg(ml)
    (isnothing(ml) || isempty(ml)) && return nothing
    m = Dict{String,Any}(String(k) => v for (k, v) in ml)
    legs_raw = get(m, "legs", nothing)
    if !isnothing(legs_raw)
        m["legs"] = map(legs_raw) do leg
            l = Dict{String,Any}(String(k) => v for (k, v) in leg)
            l["ratio_quantity"] = safeparse(Float64, get(l, "ratio_quantity", nothing))
            sp = get(l, "strike_price", nothing)
            l["strike_price"] = (isnothing(sp) || sp == "") ? nothing : safeparse(Float64, sp)
            ed = get(l, "expire_date", nothing)
            l["expire_date"] =
                (isnothing(ed) || ed == "") ? nothing :
                string(Date(string(ed), dateformat"yyyymmdd"))
            return l
        end
    end
    return m
end

# Helper: convert orders to DataFrame
function _orders_to_dataframe(orders::AbstractVector{Order})
    DataFrame(
        "Order ID" => [o.order_id for o in orders],
        "Symbol" => [o.symbol for o in orders],
        "Side" => [o.side for o in orders],
        "Status" => [o.status for o in orders],
        "Order Type" => [o.order_type for o in orders],
        "Quantity" => [o.quantity for o in orders],
        "Price" => [o.price for o in orders],
        "Submitted At" => [o.submitted_at for o in orders],
        "Delayed Until" => [o.delayed_until for o in orders],
        "Attached Orders" => [o.attached_orders for o in orders],
    )
end

set_on_order_changed(ctx::TradeContext, cb) =
    TradePush.set_on_order_changed!(ctx.inner.callbacks, cb)

function subscribe(ctx::TradeContext, topics::AbstractVector{TopicType.T})
    ch = Channel(1)
    str_topics = [string(t) for t in topics]
    cmd = SubscribeCmd(str_topics, ch)
    request(ctx, cmd)
    union!(ctx.inner.subscriptions, str_topics)
end

function unsubscribe(ctx::TradeContext, topics::AbstractVector{TopicType.T})
    ch = Channel(1)
    str_topics = [string(t) for t in topics]
    cmd = UnsubscribeCmd(str_topics, ch)
    request(ctx, cmd)
    setdiff!(ctx.inner.subscriptions, str_topics)
end

"""Paginated executions in either region. Missing `side` becomes `UnknownSide`; quantities/prices use Dec64."""
function history_executions(
    ctx::TradeContext;
    symbol::Union{String,Nothing} = nothing,
    start_at::Union{Date,Nothing} = nothing,
    end_at::Union{Date,Nothing} = nothing,
)
    # 端点每页上限 1000 条：按 1 起始的 `page` 参数翻页直到 `has_more` 为 false。
    # 用 `trade_id` 去重，某页无新增即停止，防止网关忽略 `page` 造成死循环。
    # 上限 1000 页作为兜底。
    all_trades = Execution[]
    seen = Set{String}()
    for page = 1:1000
        options = GetHistoryExecutionsOptions(
            symbol = symbol,
            start_at = start_at,
            end_at = end_at,
            page = page,
        )
        cmd = HttpGetCmd("/v1/trade/execution/history", to_dict(options), Channel(1))
        resp = request(ctx, cmd)
        resp.code == 0 ||
            @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
        parsed = JSON.parse(JSON.json(resp.data), ExecutionResponse)
        isempty(parsed.trades) && break
        added = 0
        for t in parsed.trades
            if !(t.trade_id in seen)
                push!(seen, t.trade_id)
                push!(all_trades, t)
                added += 1
            end
        end
        (parsed.has_more && added > 0) || break
    end
    return all_trades
end

"""AP accounts only. US accounts should use `history_executions`."""
function all_executions(
    ctx::TradeContext;
    symbol::Union{String,Nothing} = nothing,
    order_id::Union{String,Nothing} = nothing,
    start_at::Union{Date,DateTime,Nothing} = nothing,
    end_at::Union{Date,DateTime,Nothing} = nothing,
    page::Union{Integer,Nothing} = nothing,
)
    options = GetAllExecutionsOptions(
        symbol = symbol,
        order_id = order_id,
        start_at = start_at,
        end_at = end_at,
        page = page,
    )
    cmd = HttpGetCmd("/v3/trade/execution/all", to_dict(options), Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), AllExecutionsResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

function today_executions(ctx::TradeContext; symbol::Union{String,Nothing} = nothing)
    options = GetTodayExecutionsOptions(symbol = symbol)
    cmd = HttpGetCmd("/v1/trade/execution/today", to_dict(options), Channel(1))
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), TodayExecutionResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

# `has_more` 缺失时按 false 处理（与上游的 `#[serde(default)]` 一致）；出现但不是
# 布尔值（包括 null）则视为解码错误，而不是悄悄返回被截断的列表。
function _has_more(data)
    more = get(data, :has_more, false)
    more isa Bool || throw(ArgumentError(
        "unexpected `has_more` value in the order history response: $(repr(more))",
    ))
    return more
end

"""
    history_orders(ctx; symbol, status, side, start_at, end_at) -> DataFrame

Orders in the requested window, every page of them. The endpoint caps a response
at 1000 records and reports the overflow in `has_more`, so the SDK walks the
1-based `page` parameter until it is false: one request per page. Narrow
`start_at` / `end_at` to bound the request count; with neither set the server
defaults to a 90-day window.
"""
function history_orders(
    ctx::TradeContext;
    symbol::Union{String,Nothing} = nothing,
    status::Union{Vector{OrderStatus.T},Nothing} = nothing,
    side::Union{OrderSide.T,Nothing} = nothing,
    start_at::Union{Date,Nothing} = nothing,
    end_at::Union{Date,Nothing} = nothing,
)
    options = GetHistoryOrdersOptions(
        symbol = symbol,
        status = status,
        side = side,
        start_at = start_at,
        end_at = end_at,
    )
    params = to_dict(options)
    # 端点每页上限 1000 条，溢出通过 `has_more` 报告：按 1 起始的 `page` 参数翻页
    # 直到其为 false。用 `order_id` 去重，某页无新增即停止，防止网关忽略 `page`
    # 造成死循环；上限 1000 页作为兜底。与 `history_executions` 一致。
    orders = Order[]
    seen = Set{String}()
    for page = 1:1000
        page_params = merge(params, Dict{String,Any}("page" => page))
        cmd = HttpGetCmd("/v1/trade/order/history", page_params, Channel(1))
        resp = request(ctx, cmd)
        resp.code == 0 ||
            @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
        has_more = _has_more(resp.data)
        rows = resp.data.orders
        isempty(rows) && break
        added = 0
        for order in JSON.parse(JSON.json(map(_parse_order_data, rows)), Vector{Order})
            order.order_id in seen && continue
            push!(seen, order.order_id)
            push!(orders, order)
            added += 1
        end
        (has_more && added > 0) || break
    end
    _orders_to_dataframe(orders)
end

function today_orders(
    ctx::TradeContext;
    symbol::Union{String,Nothing} = nothing,
    status::Union{Vector{OrderStatus.T},Nothing} = nothing,
    side::Union{OrderSide.T,Nothing} = nothing,
)
    options = GetTodayOrdersOptions(symbol = symbol, status = status, side = side)
    cmd = HttpGetCmd("/v1/trade/order/today", to_dict(options), Channel(1))
    resp = request(ctx, cmd)
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    orders =
        JSON.parse(JSON.json(map(_parse_order_data, resp.data.orders)), Vector{Order})
    _orders_to_dataframe(orders)
end

function replace_order(ctx::TradeContext, options::ReplaceOrderOptions)
    cmd = HttpPutCmd("/v1/trade/order", to_dict(options), Channel(1))
    resp = request(ctx, cmd)
    if resp.code != 0
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
    return nothing
end

function submit_order(ctx::TradeContext, options::SubmitOrderOptions)
    cmd = HttpPostCmd("/v1/trade/order", to_dict(options), Channel(1))
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), SubmitOrderResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""
    submit_multileg(ctx, options::SubmitMultiLegOrderOptions) -> SubmitOrderResponse

提交多腿期权组合订单（垂直价差、跨式、勒式、领口、日历价差等），各腿作为一个
策略订单一并下单。

各腿方向由 `strategy` 与订单 `side` 隐含决定，`ratio_quantity` 必须为正数。

端点：`POST /v1/trade/order/multileg`
"""
function submit_multileg(ctx::TradeContext, options::SubmitMultiLegOrderOptions)
    # 与上游一致：strategy/side/order_type 按字符串名发送
    body = Dict{String,Any}(
        "side" => string(options.side),
        "order_type" => string(options.order_type),
        "submitted_quantity" => string(options.submitted_quantity),
        "strategy" => multileg_strategy_str(options.strategy),
        "legs" => [
            Dict{String,Any}(
                "symbol" => normalize_symbol(leg.symbol),
                "ratio_quantity" => string(leg.ratio_quantity),
            ) for leg in options.legs
        ],
    )
    isnothing(options.submitted_price) ||
        (body["submitted_price"] = string(options.submitted_price))
    isnothing(options.remark) || (body["remark"] = options.remark)
    isnothing(options.client_request_id) ||
        (body["client_request_id"] = options.client_request_id)
    isnothing(options.delayed_until) ||
        (body["delayed_until"] = _delayed_until_timestamp(options.delayed_until))
    cmd = HttpPostCmd("/v1/trade/order/multileg", body, Channel(1))
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), SubmitOrderResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

function cancel_order(ctx::TradeContext, order_id::AbstractString)
    params = Dict{String,Any}("order_id" => String(order_id))
    cmd = HttpDeleteCmd("/v1/trade/order", params, Channel(1))
    resp = request(ctx, cmd)
    if resp.code != 0
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
    return nothing
end

"""AP accounts only. US accounts should use `us_cash_and_buy_power` or `us_asset_overview`."""
function account_balance(ctx::TradeContext; currency::Union{Currency.T,Nothing} = nothing)
    params =
        isnothing(currency) ? Dict{String,Any}() :
        Dict{String,Any}("currency" => String(Symbol(currency)))
    cmd = HttpGetCmd("/v1/asset/account", params, Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return [construct(AccountBalance, item) for item in resp.data["list"]]
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""AP accounts only. US accounts should use `us_transaction_history`."""
function cash_flow(
    ctx::TradeContext;
    start_at::Date,
    end_at::Date,
    business_type::Union{Vector{BalanceType.T},Nothing} = nothing,
    symbol::Union{String,Nothing} = nothing,
    page::Union{Int,Nothing} = nothing,
    size::Union{Int,Nothing} = nothing,
)

    options = GetCashFlowOptions(
        start_time = Int(datetime2unix(DateTime(start_at))),
        end_time = Int(datetime2unix(DateTime(end_at))),
        business_type = business_type,
        symbol = symbol,
        page = page,
        size = size,
    )
    cmd = HttpGetCmd("/v1/asset/cashflow", to_dict(options), Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return [construct(CashFlow, item) for item in resp.data.list]
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""Trade fund holdings, for AP accounts only; there is no US equivalent."""
function fund_positions(ctx::TradeContext; symbol::Union{Vector{String},Nothing} = nothing)
    options = GetFundPositionsOptions(symbol = symbol)
    cmd = HttpGetCmd("/v1/asset/fund", to_dict(options), Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), FundPositionsResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""AP accounts only. US positions are in `us_asset_overview(ctx).stock_list`."""
function stock_positions(ctx::TradeContext; symbol::Union{String,Nothing} = nothing)
    options = GetStockPositionsOptions(symbol = symbol)
    cmd = HttpGetCmd("/v1/asset/stock", to_dict(options), Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return JSON.parse(JSON.json(resp.data), StockPositionsResponse)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""AP accounts only; no US equivalent. US account margin is in `us_cash_and_buy_power(ctx).margin_status`."""
function margin_ratio(ctx::TradeContext, symbol::AbstractString)
    params = Dict{String,Any}("symbol" => normalize_symbol(symbol))
    cmd = HttpGetCmd("/v1/risk/margin-ratio", params, Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        return construct(MarginRatio, resp.data)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""
    risk_assessment(ctx::TradeContext) -> RiskAssessment

Get the risk assessment (suitability questionnaire) result of the current
member from `GET /v1/members/me/risk-assessment`: risk level, score,
professional-investor status and the approval state of each item. See
[`RiskAssessment`](@ref) for the field semantics and the lenient decoding.
"""
function risk_assessment(ctx::TradeContext)
    cmd = HttpGetCmd("/v1/members/me/risk-assessment", Dict{String,Any}(), Channel(1))
    resp = request(ctx, cmd)
    if resp.code == 0
        return construct(RiskAssessment, resp.data)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

"""AP accounts only. US accounts should use `us_order_detail`."""
function order_detail(ctx::TradeContext, order_id::AbstractString)
    params = Dict{String,Any}("order_id" => String(order_id))
    cmd = HttpGetCmd("/v1/trade/order", params, Channel(1), :ap)
    resp = request(ctx, cmd)
    if resp.code == 0
        d = Dict{String,Any}(String(k) => v for (k, v) in resp.data)
        d["quantity"] = safeparse(Int64, d["quantity"])
        d["executed_quantity"] = safeparse(Int64, d["executed_quantity"])
        d["price"] = safeparse(Float64, d["price"])
        d["executed_price"] = safeparse(Float64, d["executed_price"])
        d["submitted_at"] = to_china_time(d["submitted_at"])
        d["updated_at"] =
            (isempty(d["updated_at"]) || d["updated_at"] == "0") ? nothing :
            to_china_time(d["updated_at"])
        d["trigger_at"] =
            (isempty(d["trigger_at"]) || d["trigger_at"] == "0") ? nothing :
            to_china_time(d["trigger_at"])
        d["expire_date"] = isempty(d["expire_date"]) ? nothing : Date(d["expire_date"])
        d["last_done"] = safeparse(Float64, d["last_done"])
        d["trigger_price"] = safeparse(Float64, d["trigger_price"])
        d["trailing_amount"] = safeparse(Float64, d["trailing_amount"])
        d["trailing_percent"] = safeparse(Float64, d["trailing_percent"])
        d["limit_offset"] = safeparse(Float64, d["limit_offset"])

        if haskey(d, "free_amount")
            d["free_amount"] = safeparse(Float64, d["free_amount"])
        end
        if haskey(d, "deductions_amount")
            d["deductions_amount"] = safeparse(Float64, d["deductions_amount"])
        end
        if haskey(d, "platform_deducted_amount")
            d["platform_deducted_amount"] =
                safeparse(Float64, d["platform_deducted_amount"])
        end

        if haskey(d, "history") && !isnothing(d["history"])
            d["history"] = map(d["history"]) do h
                h_dict = Dict{String,Any}(String(k) => v for (k, v) in h)
                h_dict["price"] = safeparse(Float64, h_dict["price"])
                h_dict["quantity"] = safeparse(Int64, h_dict["quantity"])
                h_dict["time"] = to_china_time(h_dict["time"])
                return h_dict
            end
        end

        if haskey(d, "charge_detail") && !isnothing(d["charge_detail"])
            cd_dict = Dict{String,Any}(String(k) => v for (k, v) in d["charge_detail"])
            if haskey(cd_dict, "total_charges") && !isnothing(cd_dict["total_charges"])
                cd_dict["total_charges"] = safeparse(Float64, cd_dict["total_charges"])
            end
            if haskey(cd_dict, "items") && !isnothing(cd_dict["items"])
                cd_dict["items"] = map(cd_dict["items"]) do item
                    item_dict = Dict{String,Any}(String(k) => v for (k, v) in item)
                    if haskey(item_dict, "fees") && !isnothing(item_dict["fees"])
                        item_dict["fees"] = map(item_dict["fees"]) do fee
                            fee_dict = Dict{String,Any}(String(k) => v for (k, v) in fee)
                            if haskey(fee_dict, "fee") && !isnothing(fee_dict["fee"])
                                fee_dict["fee"] = safeparse(Float64, fee_dict["fee"])
                            end
                            return fee_dict
                        end
                    end
                    return item_dict
                end
            end
            d["charge_detail"] = cd_dict
        end

        d["multi_leg"] = _parse_multi_leg(get(d, "multi_leg", nothing))
        d["delayed_until"] = _parse_delayed_until(get(d, "delayed_until", nothing))
        d["attached_orders"] = something(get(d, "attached_orders", nothing), [])

        return JSON.parse(JSON.json(d), OrderDetail)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

function estimate_max_purchase_quantity(
    ctx::TradeContext,
    options::EstimateMaxPurchaseQuantityOptions,
)
    cmd = HttpGetCmd("/v1/trade/estimate/buy_limit", to_dict(options), Channel(1))
    resp = request(ctx, cmd)
    if resp.code == 0
        data = resp.data
        cash_max_qty = safeparse(Int64, data["cash_max_qty"])
        margin_max_qty = safeparse(Int64, data["margin_max_qty"])
        return EstimateMaxPurchaseQuantityResponse(cash_max_qty, margin_max_qty)
    else
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    end
end

function _check_us_response(resp)
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    return resp.data
end

"""Query the paginated US-region order list."""
function _us_query_orders_body(options::GetUSHistoryOrders, now_ts::Int64)
    action =
        options.side === OrderSide.Buy ? 1 : options.side === OrderSide.Sell ? 2 : 0
    counter_ids =
        isnothing(options.symbol) || isempty(options.symbol) ? String[] :
        [symbol_to_counter_id(options.symbol)]
    start_at = options.start_at == 0 ? now_ts - 90 * 24 * 3600 : options.start_at
    end_at = options.end_at == 0 ? now_ts : options.end_at
    return Dict{String,Any}(
        "account_channel" => "",
        "action" => action,
        "start_at" => Float64(start_at),
        "end_at" => Float64(end_at),
        "counter_ids" => counter_ids,
        "security_types" => String[],
        "query_type" => options.query_type,
        "page" => options.page <= 0 ? 1 : options.page,
        "limit" => options.limit <= 0 ? 20 : options.limit,
        "query_version" => Float64(now_ts),
    )
end

function us_query_orders(ctx::TradeContext, options::GetUSHistoryOrders = GetUSHistoryOrders())
    body = _us_query_orders_body(options, floor(Int64, time()))
    resp = ApiResponse(
        Client.http_post(
            ctx.inner.config,
            "/v1/us/orders/query";
            body,
            dc_region = :us,
        ),
    )
    return USProtocol.construct_us(QueryUSOrdersResponse, _check_us_response(resp))
end

"""Get full detail for one US-region order."""
function us_order_detail(ctx::TradeContext, order_id::AbstractString)
    resp = ApiResponse(
        Client.http_get(
            ctx.inner.config,
            "/v1/us/orders/$(String(order_id))";
            dc_region = :us,
        ),
    )
    result = USProtocol.construct_us(USOrderDetailResponse, _check_us_response(resp))
    return USProtocol.normalize_symbols!(result)
end

"""Get the US account asset snapshot."""
function us_asset_overview(ctx::TradeContext)
    resp = ApiResponse(
        Client.http_get(ctx.inner.config, "/v1/us/assets/overview"; dc_region = :us),
    )
    result = USProtocol.construct_us(USAssetOverview, _check_us_response(resp))
    return USProtocol.normalize_symbols!(result)
end

"""
    us_cash_and_buy_power(ctx; currency=nothing) -> USCashAndBuyPower

US credentials required. Get buying power, cash by currency and margin status
from `GET /v1/us/assets/cash-and-buy-power`. Amounts remain decimal strings.
"""
function us_cash_and_buy_power(ctx::TradeContext; currency::Union{AbstractString,Nothing} = nothing)
    params = Dict{String,Any}()
    isnothing(currency) || (params["currency"] = String(currency))
    resp = ApiResponse(Client.http_get(ctx.inner.config, "/v1/us/assets/cash-and-buy-power";
                                      params, dc_region = :us))
    return USProtocol.construct_us(USCashAndBuyPower, _check_us_response(resp))
end
us_cash_and_buy_power(ctx::TradeContext, currency::Union{AbstractString,Nothing}) =
    us_cash_and_buy_power(ctx; currency)

"""
    us_available_holding(ctx, options::GetUSAvailableHoldingOptions) -> USAvailableHolding

US credentials required. Quantity available to trade (negative for shorts), via
`GET /v1/us/assets/available-holding`. Empty equity_type/position_side use STOCK/LONG.
"""
function us_available_holding(ctx::TradeContext, options::GetUSAvailableHoldingOptions)
    params = Dict{String,Any}(
        "symbol" => options.symbol,
        "equity_type" => isempty(options.equity_type) ? "STOCK" : options.equity_type,
        "position_side" => isempty(options.position_side) ? "LONG" : options.position_side,
    )
    resp = ApiResponse(Client.http_get(ctx.inner.config, "/v1/us/assets/available-holding";
                                      params, dc_region = :us))
    return USProtocol.construct_us(USAvailableHolding, _check_us_response(resp))
end

"""
    us_transaction_history(ctx, options::GetUSTransactionHistoryOptions) -> USTransactionHistory

US credentials required. `POST /v1/us/assets/transaction-history` returns one page.
Request dates and returned create_at/done_at use UTC DateTime. Invalid/missing
response timestamps become nothing. A page shorter than the requested size is
the last page; there is no total count. Empty filters are omitted.
"""
function us_transaction_history(ctx::TradeContext, options::GetUSTransactionHistoryOptions)
    body = Dict{String,Any}(
        "start" => floor(Int64, datetime2unix(options.start_at)),
        "end" => floor(Int64, datetime2unix(options.end_at)),
        "page" => options.page > 0 ? options.page : Int32(1),
        "size" => options.size > 0 ? options.size : Int32(20),
    )
    isempty(options.types) || (body["types"] = options.types)
    isempty(options.currency) || (body["currency"] = options.currency)
    resp = ApiResponse(Client.http_post(ctx.inner.config, "/v1/us/assets/transaction-history";
                                       body, dc_region = :us))
    return USProtocol.construct_us(USTransactionHistory, _check_us_response(resp))
end

"""
    us_exchange_rates(ctx) -> USExchangeRates

US credentials required. `GET /v1/us/assets/exchange-rates` flattens the two-level
map in universal_key/spec_key order, retaining both keys. Rates are strings.
"""
function us_exchange_rates(ctx::TradeContext)
    resp = ApiResponse(Client.http_get(ctx.inner.config, "/v1/us/assets/exchange-rates";
                                      dc_region = :us))
    return USProtocol.construct_us(USExchangeRates, _check_us_response(resp))
end

"""Get realized profit and loss for a US-region account."""
function us_realized_pl(
    ctx::TradeContext;
    currency::AbstractString = "USD",
    category::Union{AbstractString,Nothing} = nothing,
)
    params = Dict{String,Any}("currency" => String(currency))
    isnothing(category) || isempty(category) || (params["category"] = String(category))
    resp = ApiResponse(
        Client.http_get(
            ctx.inner.config,
            "/v1/us/assets/pl/realized";
            params,
            dc_region = :us,
        ),
    )
    return USProtocol.construct_us(USRealizedPL, _check_us_response(resp))
end

us_realized_pl(
    ctx::TradeContext,
    currency::AbstractString;
    category::Union{AbstractString,Nothing} = nothing,
) = us_realized_pl(ctx; currency, category)

function disconnect!(ctx::TradeContext)
    inner = ctx.inner
    _request_shutdown!(inner)
    _wait_for_task(inner.background_task, "Trade background task")
    return
end

Base.close(ctx::TradeContext) = disconnect!(ctx)
end # module Trade
