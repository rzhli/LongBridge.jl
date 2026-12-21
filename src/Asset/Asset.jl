module Asset

using Dates: datetime2unix
using ..Config
using ..Client
using ..Errors
using ..RequestPolicy: account_channel as _account_channel
using ..Utils: JSONObject, construct
using ..AssetProtocol
using ..AssetProtocol: GetStockTransfersOptions, _account_value

export AssetContext, statements, statement_download_url,
    bank_cards, edda_applications, stock_transfers_in, stock_transfers_out,
    reward_records, coupons, coupon_orders, deposits, withdrawals,
    deposit_detail, withdrawal_detail

"""
    AssetContext(config::Config.Settings)

资产/结算单上下文。无 WebSocket 连接，所有方法都是同步 HTTP 调用。
"""
struct AssetContext
    config::Config.Settings
end

_statement_type_int(t::StatementType.T) =
    t === StatementType.Daily ? 1 :
    t === StatementType.Monthly ? 2 : error("unknown StatementType: $t")

"""
    statements(ctx::AssetContext, statement_type::StatementType.T; page::Integer=1, page_size::Integer=20)

查询账户结算单列表。

# 端点
`GET /v1/statement/list`
"""
function statements(
    ctx::AssetContext,
    statement_type::StatementType.T;
    page::Integer = 1,
    page_size::Integer = 20,
)
    params = Dict{String,Any}(
        "statement_type" => _statement_type_int(statement_type),
        "start_date" => Int(page),
        "limit" => Int(page_size),
    )
    resp = ApiResponse(Client.http_get(ctx.config, "/v1/statement/list"; params))
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    construct(GetStatementListResponse, resp.data)
end

"""
    statement_download_url(ctx::AssetContext, file_key::AbstractString)

获取指定结算单的下载链接。

# 端点
`GET /v1/statement/download`
"""
function statement_download_url(ctx::AssetContext, file_key::AbstractString)
    params = Dict{String,Any}("file_key" => String(file_key))
    resp = ApiResponse(Client.http_get(ctx.config, "/v1/statement/download"; params))
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    construct(GetStatementResponse, resp.data)
end

function _account_query(params, token)
    channel = _account_channel(token)
    isnothing(channel) ? params : merge(params, Dict("account_channel" => channel))
end

function _get_account(ctx, path, params = Dict{String,Any}(); send_channel = true)
    query_for_token = send_channel ? _account_query : nothing
    resp = ApiResponse(Client.http_get(ctx.config, path; params, dc_region = :ap, query_for_token))
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    resp.data isa JSONObject || throw(ArgumentError("$path response is missing a data object"))
    resp.data
end

const _HEX_UPPER = b"0123456789ABCDEF"

function _record_id(id::AbstractString)
    trimmed = strip(id)
    isempty(trimmed) && @lperror(INVALID_ARGUMENT_CODE, "id must not be empty")
    String(trimmed)
end

_is_unset_id(id::AbstractString) = strip(id) in ("", "0")

function _encode_record_id(id::AbstractString)
    raw = codeunits(String(id))
    io = IOBuffer(sizehint = length(raw) * 3)
    @inbounds for b in raw
        is_unreserved =
            (UInt8('A') <= b <= UInt8('Z')) ||
            (UInt8('a') <= b <= UInt8('z')) ||
            (UInt8('0') <= b <= UInt8('9')) ||
            b == UInt8('-') ||
            b == UInt8('_')
        if is_unreserved
            write(io, b)
        else
            write(io, UInt8('%'), _HEX_UPPER[(b >> 4) + 1], _HEX_UPPER[(b & 0x0f) + 1])
        end
    end
    String(take!(io))
end

_deposit_detail_path(id::AbstractString) = "/v1/account/deposits/" * _encode_record_id(id)
_withdrawal_detail_path(id::AbstractString) = "/v1/account/withdrawals/" * _encode_record_id(id)

function _account_list(::Type{T}, obj, key) where {T}
    _account_value(Vector{T}, get(obj, key, nothing))
end
_filter_code(state) = isnothing(state) || Int(state) == -1 ? nothing : Int(state)
_unix_seconds(timestamp) = isnothing(timestamp) ? nothing : floor(Int64, datetime2unix(timestamp))
_page_size(size, limit) = isnothing(size) || size <= 0 ? 20 : min(size, limit)

function _transfer_query(options::GetStockTransfersOptions)
    Dict{String,Any}(
        "market" => (isnothing(options.market) ? nothing : uppercase(strip(options.market))),
        "state" => something(_filter_code(options.state), -1),
        "start" => _unix_seconds(options.start),
        "end" => _unix_seconds(options.end_),
        "page" => options.page,
        "size" => options.size,
    )
end

"""List linked bank cards and their verification, binding, eDDA, bank-securities, and FPS authorizations (AP only)."""
function bank_cards(ctx::AssetContext)
    params = Dict{String,Any}("from_app_page" => "cards")
    _account_list(BankCard, _get_account(ctx, "/v2/account/bank-cards", params), :list)
end

"""List eDDA applications for the numeric `BankCard.id` and a currency such as `HKD` (AP only)."""
function edda_applications(ctx::AssetContext, card_id::AbstractString, currency::AbstractString)
    id = strip(card_id)
    !isempty(id) && all(isdigit, id) || throw(ArgumentError("edda_applications requires a numeric BankCard.id"))
    params = Dict{String,Any}("card_id" => id, "currency" => uppercase(strip(currency)))
    data = _get_account(ctx, "/v1/account/edda-status", params)
    haskey(data, :list) && return _account_list(EddaApplication, data, :list)
    haskey(data, :status) ? [construct(EddaApplication, data)] : EddaApplication[]
end

"""List incoming stock-transfer applications as `StockTransferInResponse` (AP only)."""
function stock_transfers_in(ctx::AssetContext, options::GetStockTransfersInOptions = GetStockTransfersInOptions())
    data = _get_account(ctx, "/v1/account/stock-transfers/in", _transfer_query(options))
    construct(StockTransferInResponse, data)
end

"""List outgoing stock-transfer applications as `Vector{StockTransferOut}` (AP only)."""
function stock_transfers_out(ctx::AssetContext, options::GetStockTransfersOutOptions = GetStockTransfersOutOptions())
    data = _get_account(ctx, "/v1/account/stock-transfers/out", _transfer_query(options))
    _account_list(StockTransferOut, data, :records)
end

"""List reward-center records (AP only). The route has no date filter; page and filter by time locally."""
function reward_records(ctx::AssetContext, options::GetRewardRecordsOptions = GetRewardRecordsOptions())
    params = Dict{String,Any}(
        "current" => options.page,
        "page_size" => options.page_size,
        "reward_type" => _filter_code(options.reward_type),
    )
    construct(RewardRecordsResponse, _get_account(ctx, "/v1/account/rewards", params))
end

"""List coupons (AP only). Default: not expired. Pinned `top_list` and `bottom_list` repeat on every page."""
function coupons(ctx::AssetContext, options::GetCouponsOptions = GetCouponsOptions())
    params = Dict{String,Any}(
        "current" => options.page,
        "page_size" => options.page_size,
        "card_status" => (options.expired ? 2 : -1),
        "card_type" => options.card_type,
    )
    construct(CouponsResponse, _get_account(ctx, "/v1/account/cards", params))
end

"""List locked or settled orders for `Coupon.card_id` (32 hex characters; AP only). Avoid concurrent calls to this rate-limited route."""
function coupon_orders(ctx::AssetContext, card_id::AbstractString, order_type::CouponOrderType.T)
    id = strip(card_id)
    ncodeunits(id) == 32 && all(isxdigit, id) ||
        throw(ArgumentError("coupon_orders requires a 32-character hexadecimal Coupon.card_id, not a bank card ID"))
    params = Dict{String,Any}(
        "card_id" => id,
        "order_type" => (order_type === CouponOrderType.Locked ? "locked" : "settled"),
    )
    data = _get_account(ctx, "/v1/account/card-orders", params; send_channel = false)
    _account_list(CouponOrder, data, :orders)
end

"""List deposits (AP only), using a page size of at most 20. `has_more` indicates a full page."""
function deposits(ctx::AssetContext, options::GetDepositsOptions = GetDepositsOptions())
    size = _page_size(options.size, 20)
    states = join((Int(state) for state in options.states if state !== DepositState.Unknown), ',')
    currencies = join((uppercase(strip(currency)) for currency in options.currencies if !isempty(strip(currency))), ',')
    params = Dict{String,Any}(
        "page" => options.page,
        "size" => size,
        "states" => (isempty(states) ? nothing : states),
        "currencies" => (isempty(currencies) ? nothing : currencies),
        "from_date" => _unix_seconds(options.start),
        "to_date" => _unix_seconds(options.end_),
    )
    items = _account_list(Deposit, _get_account(ctx, "/v1/account/deposits", params), :items)
    DepositsResponse(items, length(items) >= size)
end

"""List withdrawals (AP only), using a page size of at most 50. `has_more` indicates a full page."""
function withdrawals(ctx::AssetContext, options::GetWithdrawalsOptions = GetWithdrawalsOptions())
    size = _page_size(options.size, 50)
    params = Dict{String,Any}(
        "page" => options.page,
        "size" => size,
        "begin" => _unix_seconds(options.start),
        "end" => _unix_seconds(options.end_),
    )
    data = _get_account(ctx, "/v1/account/withdrawals", params)
    items = _account_list(Withdrawal, data, :list)
    total = _account_value(Int64, get(data, :total, nothing))
    WithdrawalsResponse(items, total, length(items) >= size)
end

"""
Get the details of one deposit record by `Deposit.id` (AP only).

`DepositDetail.remark` keeps the trimmed reviewer note only when the server marks
it customer-visible (`client_to_see_remark`), the deposit is not credited, and the
note is non-blank. An empty `id` fails locally with `INVALID_ARGUMENT_CODE` (`-400001`),
and an empty record from the server fails with `RECORD_NOT_FOUND_CODE` (`-404001`).

Path: `GET /v1/account/deposits/{id}`
"""
function deposit_detail(ctx::AssetContext, id::AbstractString)
    record = _record_id(id)
    detail = construct(DepositDetail, _get_account(ctx, _deposit_detail_path(record)))
    if _is_unset_id(detail.id)
        @lperror(
            RECORD_NOT_FOUND_CODE,
            "no deposit record with id $(repr(record)) on this account; use an id from the deposit list",
        )
    end
    detail
end

"""
Get the details of one withdrawal record by `Withdrawal.id` (AP only).

Carries `admin_remark`, `statement_remark`, receiving bank details, fees and
progress steps (`progress` / `sub_steps`). An empty `id` fails locally with
`INVALID_ARGUMENT_CODE` (`-400001`), and an empty record from the server fails
with `RECORD_NOT_FOUND_CODE` (`-404001`).

Path: `GET /v1/account/withdrawals/{id}`
"""
function withdrawal_detail(ctx::AssetContext, id::AbstractString)
    record = _record_id(id)
    detail = construct(WithdrawalDetail, _get_account(ctx, _withdrawal_detail_path(record)))
    if _is_unset_id(detail.id)
        @lperror(
            RECORD_NOT_FOUND_CODE,
            "no withdrawal record with id $(repr(record)) on this account; use an id from the withdrawal list",
        )
    end
    detail
end

end # module Asset
