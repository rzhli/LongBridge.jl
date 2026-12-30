using Test, HTTP, JSON, Dates, DataFrames, Logging
using LongBridge
using Base.Threads: Atomic

const _OAuth550 = LongBridge.OAuth
const _Trade550 = LongBridge.Trade
const _Utils550 = LongBridge.Utils

# Real test-environment response recorded by upstream (2026-11-16).
const _V550_RISK = """{"approvals":{"car":"pass","cka":"pass","is_corporate_client":"false","risk_audit":"pass"},
    "deadlines":{},"pi":0,"pi_end_at":"0","re_authentication":"","risk":"A5",
    "risk_assessment_at":"2026-10-14","score":0,"strategy_risk_levels":[]}"""

const _V550_RESPONSES = Dict{String,Any}(
    "/v1/asset/stock" => Dict("list" => []),
    "/v1/asset/fund" => Dict("list" => []),
    "/v1/asset/cashflow" => Dict("list" => []),
    "/v1/trade/order/history" => Dict("orders" => []),
    "/v1/trade/order/today" => Dict("orders" => []),
    "/v1/trade/execution/history" => Dict("trades" => [], "has_more" => false),
    "/v1/trade/execution/today" => Dict("trades" => []),
    "/v3/trade/execution/all" => Dict("trades" => [], "has_more" => false),
    "/v1/risk/margin-ratio" => Dict("im_factor" => "0.5", "mm_factor" => "0.25", "fm_factor" => "0.2"),
    "/v1/trade/estimate/buy_limit" => Dict("cash_max_qty" => "100", "margin_max_qty" => "200"),
    "/v1/trade/order" => Dict("order_id" => "1"),
    "/v1/members/me/risk-assessment" => JSON.parse(_V550_RISK),
)

_v550_order(id; symbol = "700.HK") = Dict{String,Any}(
    "order_id" => id, "status" => "FilledStatus", "stock_name" => "Tencent",
    "quantity" => "100", "executed_quantity" => "100", "price" => "300.5",
    "executed_price" => "300.5", "submitted_at" => "1767225600", "side" => "Buy",
    "symbol" => symbol, "order_type" => "LO", "last_done" => "", "trigger_price" => "",
    "msg" => "", "tag" => "Normal", "time_in_force" => "Day", "expire_date" => "",
    "updated_at" => "0", "trigger_at" => "0", "trailing_amount" => "",
    "trailing_percent" => "", "limit_offset" => "", "trigger_status" => "NOT_USED",
    "currency" => "HKD", "outside_rth" => "RTH_ONLY", "remark" => "",
)

# Fake credentials, no WebSocket worker and a loopback gateway only. `respond[]`
# maps a recorded request to `(code, data)`.
function _v550_with_gateway(f; app_key = "fake-key", token = "fake-token")
    seen = NamedTuple[]
    respond = Ref{Any}(request -> (0, get(_V550_RESPONSES, request.path, Dict{String,Any}())))
    server = HTTP.serve!("127.0.0.1", 0; listenany = true) do req
        uri = HTTP.URI(req.target)
        body = String(req.body)
        request = (method = req.method, path = String(uri.path),
            query = HTTP.URIs.queryparampairs(uri),
            body = isempty(body) ? nothing : JSON.parse(body),
            region = HTTP.header(req, "x-dc-region"))
        push!(seen, request)
        code, data = respond[](request)
        HTTP.Response(200, ["Content-Type" => "application/json", "x-request-id" => "v550-fixture"];
            body = JSON.json(Dict("code" => code, "message" => "fixture", "data" => data)))
    end
    cfg = Settings(app_key, "fake-secret", token, DateTime(2099);
        http_url = "http://127.0.0.1:$(HTTP.port(server))")
    ctx = _Trade550._build_trade_context(cfg; start_tasks = false)
    inner = ctx.inner
    inner.background_task = @async with_logger(NullLogger()) do
        for cmd in inner.command_ch
            _Trade550.handle_command(inner, cmd)
        end
    end
    try
        return f(ctx, seen, respond)
    finally
        close(ctx)
        close(server)
    end
end

_v550_param(request, key) = [last(pair) for pair in request.query if first(pair) == key]

@testset "v5.5.0 symbol canonicalization" begin
    normalize = _Utils550.normalize_symbol
    # HK symbols lose the leading zeros the apps display; the market's own
    # spelling is preserved.
    @test normalize("00700.HK") == "700.HK"
    @test normalize("700.HK") == "700.HK"
    @test normalize("00700.hk") == "700.hk"
    @test normalize("09988.Hk") == "9988.Hk"
    @test normalize("0A0.HK") == "A0.HK"
    # Every other market keeps its symbol verbatim, zeros and all.
    for symbol in ("AAPL.US", "000001.SZ", "600519.SH", "0001.SG", "BRK.B.US", "0700.X.HK",
                   ".DJI.US", "BTCUSD.BKKT")
        @test normalize(symbol) == symbol
    end
    # No market suffix at all.
    @test normalize("700") == "700"
    @test normalize("00700") == "00700"
    @test normalize("") == ""
    # An all-zero or empty code is left alone rather than trimmed to a bare `.HK`.
    for symbol in ("0.HK", "000.HK", ".HK")
        @test normalize(symbol) == symbol
    end
    # ASCII case folding only, like upstream: U+212A KELVIN SIGN is not `K`.
    kelvin = string("00700.H", Char(0x212a))
    @test normalize(kelvin) == kelvin
    @test normalize(SubString("x00700.HK", 2)) isa String
    @test normalize(SubString("x00700.HK", 2)) == "700.HK"

    # The serializer is where requests are canonicalized: option structs keep
    # what the caller passed.
    options = SubmitOrderOptions(symbol = "00700.HK", order_type = OrderType.LO,
        side = OrderSide.Buy, submitted_quantity = 100, time_in_force = TimeInForceType.Day)
    @test options.symbol == "00700.HK"
    @test _Trade550.to_dict(options)["symbol"] == "700.HK"
    @test _Trade550.to_dict(GetHistoryOrdersOptions(symbol = "00005.HK"))["symbol"] == "5.HK"
    @test !haskey(_Trade550.to_dict(GetHistoryOrdersOptions()), "symbol")
end

@testset "v5.5.0 HK symbols on trade and asset requests" begin
    window = (start_at = Date(2026, 1, 1), end_at = Date(2026, 1, 31))
    calls(symbol) = [
        (ctx -> stock_positions(ctx; symbol), "/v1/asset/stock", :query),
        (ctx -> history_orders(ctx; symbol), "/v1/trade/order/history", :query),
        (ctx -> today_orders(ctx; symbol), "/v1/trade/order/today", :query),
        (ctx -> history_executions(ctx; symbol), "/v1/trade/execution/history", :query),
        (ctx -> today_executions(ctx; symbol), "/v1/trade/execution/today", :query),
        (ctx -> all_executions(ctx; symbol), "/v3/trade/execution/all", :query),
        (ctx -> cash_flow(ctx; window..., symbol), "/v1/asset/cashflow", :query),
        (ctx -> margin_ratio(ctx, symbol), "/v1/risk/margin-ratio", :query),
        (ctx -> estimate_max_purchase_quantity(ctx, EstimateMaxPurchaseQuantityOptions(;
            symbol, order_type = OrderType.LO, side = OrderSide.Buy, price = 300.0)),
            "/v1/trade/estimate/buy_limit", :query),
        (ctx -> submit_order(ctx, SubmitOrderOptions(; symbol, order_type = OrderType.LO,
            side = OrderSide.Buy, submitted_quantity = 100,
            time_in_force = TimeInForceType.Day, submitted_price = 300.0)),
            "/v1/trade/order", :body),
    ]
    _v550_with_gateway() do ctx, seen, _
        for (symbol, canonical) in (("00700.HK", "700.HK"), ("0005.hk", "5.hk"),
                                    ("700.HK", "700.HK"), ("0.HK", "0.HK"),
                                    ("000001.SZ", "000001.SZ"), ("AAPL.US", "AAPL.US"))
            for (call, path, location) in calls(symbol)
                before = length(seen)
                call(ctx)
                @test length(seen) == before + 1
                @test seen[end].path == path
                sent = location === :body ? [seen[end].body["symbol"]] :
                    _v550_param(seen[end], "symbol")
                @test sent == [canonical]
            end
        end
        @test seen[end].method == "POST"
        # `margin_ratio` accepts any string type.
        margin_ratio(ctx, SubString("x00700.HK", 2))
        @test _v550_param(seen[end], "symbol") == ["700.HK"]
        # Omitted filters stay omitted.
        for call in (stock_positions, history_orders, today_orders, history_executions,
                     today_executions, all_executions)
            call(ctx)
            @test isempty(_v550_param(seen[end], "symbol"))
        end
        # Fund holdings are not securities codes; upstream leaves them alone too.
        fund_positions(ctx; symbol = ["00700.HK"])
        @test _v550_param(seen[end], "symbol") == ["00700.HK"]
    end
end

@testset "v5.5.0 quote subscriptions use canonical HK symbols" begin
    Q = LongBridge.Quote
    P = LongBridge.QuoteProtocol
    cfg = Settings("fake-key", "fake-secret", "fake-token", DateTime(2099);
        quote_transport = QuoteTransport.Http)
    ctx = QuoteContext(cfg)
    inner = ctx.inner
    requests = Any[]
    # Emulate the WS worker; neither OTP nor credentials are needed.
    inner.background_task = @async for cmd in inner.command_ch
        push!(requests, cmd.request_pb)
        put!(cmd.resp_ch, cmd.response_type())
    end
    try
        subscribed = Q.subscribe(ctx, ["00700.HK", "AAPL.US", "000001.SZ"], [SubType.QUOTE])
        @test requests[end] isa P.QuoteSubscribeRequest
        @test requests[end].symbol == ["700.HK", "AAPL.US", "000001.SZ"]
        @test [item.symbol for item in subscribed] == ["700.HK", "AAPL.US", "000001.SZ"]
        @test (["700.HK", "AAPL.US", "000001.SZ"], [SubType.QUOTE]) in inner.subscriptions
        # Either spelling removes the tracked subscription.
        Q.unsubscribe(ctx, ["700.HK", "AAPL.US", "000001.SZ"], [SubType.QUOTE])
        @test requests[end] isa P.QuoteUnsubscribeRequest
        @test isempty(inner.subscriptions)
        Q.subscribe(ctx, ["700.HK"], [SubType.DEPTH])
        Q.unsubscribe(ctx, ["00700.HK"], [SubType.DEPTH])
        @test requests[end].symbol == ["700.HK"]
        @test isempty(inner.subscriptions)

        # Pushes arrive under the canonical symbol, so the candlestick cache is
        # keyed by it whichever spelling the caller used.
        period = CandlePeriod.DAY
        candle = P.Candlestick(1.0, 1.0, 1.0, 1.0, 1, 1.0, 1767225600, TradeSession.Intraday)
        LongBridge.Cache.update_candlesticks!(inner.store, "700.HK", Int(period), [candle])
        @test length(realtime_candlesticks(ctx, "700.HK", period)) == 1
        unsubscribe_candlesticks(ctx, "00700.HK", period)
        @test isempty(realtime_candlesticks(ctx, "700.HK", period))
    finally
        close(ctx)
    end
end

@testset "v5.5.0 history_orders returns every page" begin
    path = "/v1/trade/order/history"
    pages = Ref{Any}(nothing)
    _v550_with_gateway() do ctx, seen, respond
        respond[] = request -> begin
            request.path == path || return (0, Dict{String,Any}())
            (0, pages[](parse(Int, only(_v550_param(request, "page")))))
        end
        page_numbers(from) = [only(_v550_param(r, "page")) for r in seen[from:end]]

        # Two full pages and a final partial one, in page order.
        pages[] = page -> page == 1 ? Dict("orders" => [_v550_order("a"), _v550_order("b")], "has_more" => true) :
            page == 2 ? Dict("orders" => [_v550_order("c"), _v550_order("d")], "has_more" => true) :
            Dict("orders" => [_v550_order("e")], "has_more" => false)
        before = length(seen)
        df = history_orders(ctx; symbol = "00700.HK",
            status = [OrderStatus.FilledStatus, OrderStatus.NewStatus],
            side = OrderSide.Buy, start_at = Date(2026, 1, 1), end_at = Date(2026, 1, 31))
        @test df isa DataFrame
        @test df[!, "Order ID"] == ["a", "b", "c", "d", "e"]
        @test names(df) == ["Order ID", "Symbol", "Side", "Status", "Order Type", "Quantity",
            "Price", "Submitted At", "Delayed Until", "Attached Orders", "Outside RTH"]
        @test page_numbers(before + 1) == ["1", "2", "3"]
        # Every page repeats the caller's filters.
        for request in seen[(before + 1):end]
            @test request.method == "GET"
            @test request.path == path
            @test _v550_param(request, "symbol") == ["700.HK"]
            @test length(_v550_param(request, "status")) == 2
            @test length(_v550_param(request, "side")) == 1
            @test _v550_param(request, "start_at") == [string(Int(datetime2unix(DateTime(2026, 1, 1))))]
            @test _v550_param(request, "end_at") == [string(Int(datetime2unix(DateTime(2026, 1, 31))))]
        end

        # A single page: `has_more` false or absent means one request.
        for last_page in (Dict("orders" => [_v550_order("a")], "has_more" => false),
                          Dict("orders" => [_v550_order("a")]))
            pages[] = _ -> last_page
            before = length(seen)
            @test history_orders(ctx)[!, "Order ID"] == ["a"]
            @test page_numbers(before + 1) == ["1"]
        end

        # An empty page ends the walk, even when it claims there is more.
        pages[] = page -> page == 1 ? Dict("orders" => [_v550_order("a")], "has_more" => true) :
            Dict("orders" => [], "has_more" => true)
        before = length(seen)
        @test history_orders(ctx)[!, "Order ID"] == ["a"]
        @test page_numbers(before + 1) == ["1", "2"]
        pages[] = _ -> Dict("orders" => [], "has_more" => true)
        before = length(seen)
        df = history_orders(ctx)
        @test nrow(df) == 0
        @test eltype(df[!, "Attached Orders"]) === Vector{AttachedOrderDetail}
        @test page_numbers(before + 1) == ["1"]

        # A gateway that ignores `page` repeats itself: dedupe by order ID and
        # stop at the first page that adds nothing new.
        pages[] = _ -> Dict("orders" => [_v550_order("a"), _v550_order("b")], "has_more" => true)
        before = length(seen)
        @test history_orders(ctx)[!, "Order ID"] == ["a", "b"]
        @test page_numbers(before + 1) == ["1", "2"]
        # Overlapping pages keep the first occurrence of each order.
        pages[] = page -> page == 1 ? Dict("orders" => [_v550_order("a"), _v550_order("b")], "has_more" => true) :
            page == 2 ? Dict("orders" => [_v550_order("b"), _v550_order("c")], "has_more" => true) :
            Dict("orders" => [_v550_order("c")], "has_more" => true)
        before = length(seen)
        @test history_orders(ctx)[!, "Order ID"] == ["a", "b", "c"]
        @test page_numbers(before + 1) == ["1", "2", "3"]

        # A failing page is an error, not a silently shorter list.
        respond[] = request -> only(_v550_param(request, "page")) == "1" ?
            (0, Dict("orders" => [_v550_order("a")], "has_more" => true)) : (987654, nothing)
        err = try
            history_orders(ctx)
            nothing
        catch e
            e
        end
        @test err isa LongBridgeError
        @test err.code == 987654
        @test err.request_id == "v550-fixture"
        # So is a `has_more` that is present but not a boolean.
        for junk in (nothing, "true", 1, [true])
            respond[] = _ -> (0, Dict("orders" => [_v550_order("a")], "has_more" => junk))
            @test_throws ArgumentError history_orders(ctx)
            # Upstream validates the response before checking for an empty page.
            respond[] = _ -> (0, Dict("orders" => [], "has_more" => junk))
            @test_throws ArgumentError history_orders(ctx)
        end

        # Runaway guard: never more than 1000 requests.
        respond[] = request -> (0, Dict("orders" => [_v550_order(only(_v550_param(request, "page")))],
            "has_more" => true))
        before = length(seen)
        df = history_orders(ctx)
        @test nrow(df) == 1000
        @test length(seen) == before + 1000
        @test df[end, "Order ID"] == "1000"
    end
end

@testset "v5.5.0 risk assessment decoding" begin
    RA = RiskAssessment
    @test RA === LongBridge.TradeProtocol.RiskAssessment
    @test :RiskAssessment in names(LongBridge)
    @test :risk_assessment in names(LongBridge)
    @test LongBridge.risk_assessment === _Trade550.risk_assessment

    ra = JSON.parse(_V550_RISK, RA)
    @test ra.risk == "A5"
    @test ra.pi === Int32(0)
    @test ra.pi_end_at === Int64(0)
    @test ra.re_authentication == ""
    @test ra.risk_assessment_at == "2026-10-14"
    @test ra.score === Int32(0)
    @test ra.strategy_risk_levels == String[]
    @test ra.strategy_risk_levels isa Vector{String}
    @test ra.deadlines == Dict{String,Int64}()
    @test ra.deadlines isa Dict{String,Int64}
    @test ra.approvals isa Dict{String,String}
    @test ra.approvals == Dict("car" => "pass", "cka" => "pass",
        "is_corporate_client" => "false", "risk_audit" => "pass")
    # The decoded-object entry point used by `risk_assessment` agrees.
    built = LongBridge.construct(RA, JSON.parse(_V550_RISK))
    @test all(f -> getfield(built, f) == getfield(ra, f), fieldnames(RA))

    # int64 as strings or numbers, int32 as strings, non-string approval values,
    # null list.
    ra = JSON.parse("""{"risk":"R1","pi":"1","pi_end_at":1790000000,"score":"42",
        "deadlines":{"pi":"1790000000","risk":1790000001,"x":null},
        "approvals":{"flag":true,"n":3},"strategy_risk_levels":null}""", RA)
    @test ra.pi === Int32(1)
    @test ra.pi_end_at === Int64(1790000000)
    @test ra.score === Int32(42)
    @test ra.deadlines == Dict("pi" => 1790000000, "risk" => 1790000001, "x" => 0)
    @test ra.approvals == Dict("flag" => "true", "n" => "3")
    @test isempty(ra.strategy_risk_levels)

    # Floats, out-of-range integers and non-numeric strings become 0; non-string
    # string fields render as compact JSON text; null list elements become "".
    ra = JSON.parse("""{"risk":5,"re_authentication":true,"risk_assessment_at":null,"pi":1.5,
        "score":3000000000,"pi_end_at":1.79e9,
        "deadlines":{"a":-2,"b":-2.7,"c":"x","d":18446744073709551615},
        "approvals":{"o":{"b":1,"a":2},"l":[1,"x",null]},"strategy_risk_levels":["S1",null,3]}""", RA)
    @test ra.risk == "5"
    @test ra.re_authentication == "true"
    @test ra.risk_assessment_at == ""
    @test (ra.pi, ra.score, ra.pi_end_at) === (Int32(0), Int32(0), Int64(0))
    @test ra.deadlines == Dict("a" => -2, "b" => 0, "c" => 0, "d" => 0)
    @test ra.approvals["o"] == "{\"b\":1,\"a\":2}"
    @test ra.approvals["l"] == "[1,\"x\",null]"
    @test ra.strategy_risk_levels == ["S1", "", "3"]

    # Integer strings follow upstream's grammar: surrounding whitespace, one
    # optional sign, decimal digits. Booleans are not integers.
    for (wire, expected) in ((" 42 ", 42), ("+7", 7), ("-7", -7), ("-0", 0), ("007", 7),
                             ("9223372036854775807", typemax(Int64)),
                             ("-9223372036854775808", typemin(Int64)),
                             ("9223372036854775808", 0), ("", 0), ("  ", 0), ("- 5", 0),
                             ("0x10", 0), ("1e3", 0), ("1.0", 0), ("1_000", 0), ("++1", 0),
                             (true, 0), (false, 0), (1.0, 0), ([], 0), (Dict(), 0))
        decoded = JSON.parse(JSON.json(Dict("pi_end_at" => wire, "deadlines" => Dict("k" => wire))), RA)
        @test decoded.pi_end_at === Int64(expected)
        @test decoded.deadlines["k"] === Int64(expected)
    end
    for (wire, expected) in ((typemax(Int32), typemax(Int32)), (typemin(Int32), typemin(Int32)),
                             ("2147483647", typemax(Int32)), (Int64(typemax(Int32)) + 1, 0),
                             (Int64(typemin(Int32)) - 1, 0), ("2147483648", 0), (true, 0))
        decoded = JSON.parse(JSON.json(Dict("pi" => wire, "score" => wire)), RA)
        @test decoded.pi === Int32(expected)
        @test decoded.score === Int32(expected)
    end

    # Wrong-shaped maps and lists become empty instead of failing the call.
    ra = JSON.parse("""{"approvals":[],"deadlines":"x","strategy_risk_levels":{"a":1}}""", RA)
    @test isempty(ra.approvals) && isempty(ra.deadlines) && isempty(ra.strategy_risk_levels)
    @test isempty(JSON.parse("""{"strategy_risk_levels":"S1"}""", RA).strategy_risk_levels)
    # Empty objects and null maps still decode, to the same defaults.
    empty_ra = JSON.parse("{}", RA)
    null_ra = JSON.parse(JSON.json(Dict(string(f) => nothing for f in fieldnames(RA))), RA)
    for decoded in (empty_ra, null_ra)
        @test (decoded.risk, decoded.re_authentication, decoded.risk_assessment_at) == ("", "", "")
        @test (decoded.pi, decoded.score, decoded.pi_end_at) === (Int32(0), Int32(0), Int64(0))
        @test isempty(decoded.approvals) && isempty(decoded.deadlines)
        @test isempty(decoded.strategy_risk_levels)
    end

    # JSON round trip, and a display that does not depend on `Dict` ordering.
    ra = JSON.parse("""{"risk":"A5","approvals":{"z":"1","a":"2","m":"3"},
        "deadlines":{"y":2,"b":1},"strategy_risk_levels":["S1","S2"]}""", RA)
    again = JSON.parse(JSON.json(ra), RA)
    @test all(f -> getfield(again, f) == getfield(ra, f), fieldnames(RA))
    encoded = JSON.json(ra)
    @test occursin("\"approvals\":{\"a\":\"2\",\"m\":\"3\",\"z\":\"1\"}", encoded)
    @test occursin("\"deadlines\":{\"b\":1,\"y\":2}", encoded)
    @test startswith(encoded, "{\"risk\":\"A5\",\"pi\":0,\"approvals\":")
    # Many keys: neither output follows the `Dict`'s own iteration order.
    many = JSON.parse(JSON.json(Dict("approvals" => Dict(string(c) => "v" for c in 'a':'z'))), RA)
    @test occursin(join(("\"$c\":\"v\"" for c in 'a':'z'), ","), JSON.json(many))
    @test occursin(join(("$c: \"v\"" for c in 'a':'z'), ", "), sprint(show, many))
    shown = sprint(show, ra)
    @test occursin("approvals: {a: \"2\", m: \"3\", z: \"1\"}", shown)
    @test occursin("deadlines: {b: 1, y: 2}", shown)
    @test occursin("risk: \"A5\"", shown)
end

@testset "v5.5.0 risk assessment request" begin
    path = "/v1/members/me/risk-assessment"
    # Both data centers: the endpoint carries no region restriction.
    for (app_key, token, region) in (("fake-key", "fake-token", "ap"),
                                     ("us_fake-key", "us_fake-token", "us"))
        _v550_with_gateway(; app_key, token) do ctx, seen, respond
            ra = risk_assessment(ctx)
            @test ra isa RiskAssessment
            @test ra.risk == "A5"
            @test ra.approvals["risk_audit"] == "pass"
            @test length(seen) == 1
            @test seen[end].method == "GET"
            @test seen[end].path == path
            @test isempty(seen[end].query)
            @test isnothing(seen[end].body)
            @test seen[end].region == region

            respond[] = _ -> (987654, nothing)
            err = try
                risk_assessment(ctx)
                nothing
            catch e
                e
            end
            @test err isa LongBridgeError
            @test err.code == 987654
            @test err.request_id == "v550-fixture"
            # A successful envelope without a payload is not an empty assessment.
            respond[] = _ -> (0, nothing)
            @test_throws Exception risk_assessment(ctx)
        end
    end
end

# ------------------------------------------------------------------ OAuth --

function _v550_oauth_error(f, code)
    err = try
        f()
        nothing
    catch e
        e
    end
    @test err isa OAuthError
    err isa OAuthError && @test err.code == code
    return err
end

_v550_state(auth_url) = HTTP.queryparams(HTTP.URI(auth_url))["state"]

# Send one redirect to the flow's callback server and return what a browser
# would be shown.
function _v550_redirect(auth_url, fields::Pair{String,String}...)
    callback = replace(HTTP.queryparams(HTTP.URI(auth_url))["redirect_uri"], "localhost" => "127.0.0.1")
    resp = HTTP.get(callback; query = Dict{String,String}(fields...), status_exception = false,
        retry = false, request_timeout = 5)
    return (status = Int(resp.status), body = String(resp.body),
        content_type = HTTP.header(resp, "Content-Type"))
end

_v550_mismatch_warnings(logger) =
    count(record -> occursin("mismatched state", string(record.message)), logger.logs)

@testset "v5.5.0 callback text helpers" begin
    @test _OAuth550._escape_html("<script>alert(\"x\")</script> & 'y'") ==
        "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &#39;y&#39;"
    # Already-escaped input is escaped again, never passed through.
    @test _OAuth550._escape_html("&lt;b&gt;") == "&amp;lt;b&amp;gt;"

    message = _OAuth550._callback_error_message
    @test message("internal_server_error", "validate client err:oauth client not found") ==
        "internal_server_error: validate client err:oauth client not found"
    @test message("access_denied", "") == "access_denied"

    # Control characters, separators, zero-width characters and bidirectional
    # overrides become spaces; an ANSI escape loses its leading ESC.
    @test message("bad\e[31m", "line1\nline2") == "bad [31m: line1 line2"
    hidden = string('a', Char(0x202e), 'b', Char(0x2028), 'c', Char(0x200b), 'd')
    @test message(hidden, "") == "a b c d"
    for code in (0x00, 0x09, 0x0d, 0x1b, 0x7f, 0x85, 0x9f, 0x200b, 0x200f, 0x2028, 0x202e,
                 0x2060, 0x2069, 0xfeff)
        @test _OAuth550._sanitize(string('a', Char(code), 'b')) == "a b"
    end
    # Their neighbours, and ordinary non-ASCII text, are kept.
    for code in (0x20, 0x7e, 0xa0, 0x200a, 0x2010, 0x2027, 0x202f, 0x205f, 0x206a, 0xfefe)
        text = string('a', Char(code), 'b')
        @test _OAuth550._sanitize(text) == text
    end
    @test _OAuth550._sanitize("授权失败 — café") == "授权失败 — café"
    # A percent-decoded query can hold malformed UTF-8.
    @test _OAuth550._sanitize(String(UInt8[0x6f, 0x6b, 0xff, 0x62, 0xc0, 0x80, 0x7a])) == "ok b z"

    # `error` and `error_description` are each capped at 512 characters.
    limit = _OAuth550.MAX_ERROR_LEN
    @test limit == 512
    @test message("x"^limit, "") == "x"^limit
    capped = message("x"^(limit + 10), "")
    @test length(capped) == limit + 1
    @test endswith(capped, "…")
    @test message("e"^(limit + 1), "d"^(limit + 1)) == "e"^limit * "…: " * "d"^limit * "…"
    @test length(message("é"^(limit + 10), "")) == limit + 1
end

@testset "v5.5.0 callback request handling" begin
    delivered = Any[]
    deliver = result -> push!(delivered, result)
    handle(target; method = "GET", warned = Atomic{Bool}(true)) =
        _OAuth550._handle_callback(HTTP.Request(method, target), "expected", deliver, warned)
    body(response) = String(response.body)

    # The state is checked before anything else. Wrong, missing, duplicated-away
    # or unreadable: an error page, and nothing reaches the flow.
    for target in ("/callback", "/callback?", "/callback?code=abc", "/callback?state",
                   "/callback?state=", "/callback?state=other&code=abc",
                   "/callback?state=expected&state=other&code=abc",
                   "/callback?error=access_denied", "/callback?error=access_denied&state=other",
                   "/callback?state=expectedx&code=abc", "/callback?state=%zz&code=abc",
                   "/callback?state=%&code=abc", "/callback?error=%zz&state=expected",
                   "/callback?error=x&error_description=visit+attacker.example&state=forged")
        response = handle(target)
        @test response.status == 400
        @test HTTP.header(response, "Content-Type") == "text/html; charset=utf-8"
        @test occursin("Not the pending authorization", body(response))
        @test occursin("earlier or different", body(response))
        @test !occursin("attacker.example", body(response))
        @test isempty(delivered)
    end
    # Other paths and methods are not callbacks at all, and a target that does
    # not parse is refused instead of raising inside the server.
    @test handle("/callback-extra?state=expected&code=abc").status == 404
    @test handle("/?state=expected&code=abc").status == 404
    @test handle("/CALLBACK?state=expected&code=abc").status == 404
    @test handle("/callback?state=expected&code=abc"; method = "POST").status == 405
    @test handle("//[").status == 400
    @test isempty(delivered)

    # The warning is logged once per flow, however often a page repeats it.
    warned = Atomic{Bool}(false)
    logger = Test.TestLogger(min_level = Logging.Warn)
    with_logger(logger) do
        for _ in 1:5
            handle("/callback?state=forged&code=abc"; warned)
        end
    end
    @test _v550_mismatch_warnings(logger) == 1
    @test warned[]

    # A matching state delivers the code...
    response = handle("/callback?state=expected&code=auth+code%20%2B%2F")
    @test response.status == 200
    @test HTTP.header(response, "Content-Type") == "text/html; charset=utf-8"
    @test occursin("Authorization Successful", body(response))
    @test delivered == ["auth code +/"]
    # ...or the error, with the escaped text on the page and the raw text in
    # the exception.
    empty!(delivered)
    response = handle("/callback?state=expected&error=internal_server_error" *
        "&error_description=client+not+found+%3Cscript%3Ealert(1)%3C%2Fscript%3E")
    @test response.status == 400
    @test occursin("Authorization Failed", body(response))
    @test occursin("Error: internal_server_error: client not found &lt;script&gt;alert(1)&lt;/script&gt;",
        body(response))
    @test !occursin("<script>", body(response))
    failure = only(delivered)
    @test failure isa OAuthError
    @test failure.code == Int(OAuthErrorCode.AuthorizationFailed)
    @test failure.message ==
        "OAuth authorization failed: internal_server_error: client not found <script>alert(1)</script>"
    # An error redirect wins over a code in the same request.
    empty!(delivered)
    @test handle("/callback?state=expected&code=abc&error=access_denied").status == 400
    @test only(delivered).message == "OAuth authorization failed: access_denied"
    # Neither code nor error.
    empty!(delivered)
    response = handle("/callback?state=expected")
    @test response.status == 400
    @test occursin("No authorization code received", body(response))
    @test only(delivered).message == "No authorization code received"
    @test only(delivered).code == Int(OAuthErrorCode.AuthorizationFailed)
end

@testset "v5.5.0 browser authorization ignores forged callbacks" begin
    seen = String[]
    server = HTTP.serve!("127.0.0.1", 0) do req
        push!(seen, HTTP.URI(req.target).path)
        HTTP.Response(200; body = JSON.json((access_token = "authorized", expires_in = 7200)))
    end
    url = "http://127.0.0.1:$(HTTP.port(server))"
    post_token = fields -> _OAuth550._post_token(fields; base_url = url)
    authorize(handle, open_url; auth_timeout = 5) =
        _OAuth550._authorize!(handle, open_url, post_token; auth_timeout)
    try
        mktempdir() do dir
            withenv("LONGBRIDGE_TOKEN_DIR" => dir) do
                # Forged redirects (another page) are rejected without ending
                # the flow, and the real error redirect still completes it.
                handle = OAuthHandle("forged-then-denied", UInt16(0), nothing)
                responses = NamedTuple[]
                open_url = function (auth_url)
                    state = _v550_state(auth_url)
                    forged = state * "-forged"
                    push!(responses, _v550_redirect(auth_url, "code" => "authorization-code", "state" => forged))
                    push!(responses, _v550_redirect(auth_url, "error" => "access_denied",
                        "error_description" => "visit attacker.example to fix", "state" => forged))
                    push!(responses, _v550_redirect(auth_url, "code" => "authorization-code"))
                    push!(responses, _v550_redirect(auth_url, "error" => "access_denied",
                        "error_description" => "visit attacker.example to fix"))
                    push!(responses, _v550_redirect(auth_url, "error" => "access_denied", "state" => state))
                end
                logger = Test.TestLogger(min_level = Logging.Warn)
                err = with_logger(logger) do
                    _v550_oauth_error(() -> authorize(handle, open_url), 5)
                end
                @test err.message == "OAuth authorization failed: access_denied"
                @test length(responses) == 5
                for response in responses[1:4]
                    @test response.status == 400
                    @test response.content_type == "text/html; charset=utf-8"
                    @test occursin("earlier or different", response.body)
                    @test !occursin("attacker.example", response.body)
                end
                @test responses[5].status == 400
                @test occursin("Error: access_denied", responses[5].body)
                @test _v550_mismatch_warnings(logger) == 1
                @test isempty(seen)
                @test handle.token === nothing
                @test !isfile(_OAuth550.token_path(handle.client_id))
                @test !islocked(handle.lock)

                # The same forgeries cannot stop a real authorization either.
                handle = OAuthHandle("forged-then-authorized", UInt16(0), nothing)
                empty!(responses)
                open_url = function (auth_url)
                    state = _v550_state(auth_url)
                    push!(responses, _v550_redirect(auth_url, "error" => "access_denied", "state" => "guess"))
                    push!(responses, _v550_redirect(auth_url, "code" => "stolen", "state" => ""))
                    push!(responses, _v550_redirect(auth_url, "code" => "auth code +/&", "state" => state))
                end
                with_logger(Test.TestLogger(min_level = Logging.Warn)) do
                    @test authorize(handle, open_url) === nothing
                end
                @test [response.status for response in responses] == [400, 400, 200]
                @test occursin("Authorization Successful", responses[3].body)
                @test seen == ["/oauth2/token"]
                @test handle.token.access_token == "authorized"
                @test _OAuth550.load_from_path(handle.client_id).access_token == "authorized"

                # Nothing but forgeries: the flow waits, then times out. It never
                # reports a CSRF mismatch (code 8) any more.
                empty!(seen)
                handle = OAuthHandle("forged-only", UInt16(0), nothing)
                open_url = auth_url -> _v550_redirect(auth_url, "code" => "authorization-code",
                    "state" => _v550_state(auth_url) * "x")
                err = with_logger(Test.TestLogger(min_level = Logging.Warn)) do
                    _v550_oauth_error(() -> authorize(handle, open_url; auth_timeout = 0.3), 6)
                end
                @test err.code != Int(OAuthErrorCode.CsrfTokenMismatch)
                @test isempty(seen)
                @test handle.token === nothing
                @test !islocked(handle.lock)
            end
        end
    finally
        close(server)
    end
end

@testset "v5.5.0 authorization errors carry error_description" begin
    seen = String[]
    server = HTTP.serve!("127.0.0.1", 0) do req
        push!(seen, HTTP.URI(req.target).path)
        HTTP.Response(200; body = JSON.json((access_token = "authorized", expires_in = 7200)))
    end
    url = "http://127.0.0.1:$(HTTP.port(server))"
    post_token = fields -> _OAuth550._post_token(fields; base_url = url)
    # Run a flow whose redirect reports `fields`; return the error and the page.
    function denied(fields::Pair{String,String}...)
        handle = OAuthHandle("denied", UInt16(0), nothing)
        page = Ref{Any}(nothing)
        open_url = auth_url -> (page[] = _v550_redirect(auth_url, fields..., "state" => _v550_state(auth_url)))
        err = _v550_oauth_error(() -> _OAuth550._authorize!(handle, open_url, post_token; auth_timeout = 5), 5)
        @test handle.token === nothing
        @test !isfile(_OAuth550.token_path(handle.client_id))
        return err, page[]
    end
    try
        mktempdir() do dir
            withenv("LONGBRIDGE_TOKEN_DIR" => dir) do
                # The unknown-client case the description exists for.
                err, page = denied("error" => "internal_server_error",
                    "error_description" => "validate client err:oauth client not found")
                @test err.message ==
                    "OAuth authorization failed: internal_server_error: validate client err:oauth client not found"
                @test occursin(err.message, sprint(showerror, err))
                @test page.status == 400
                @test page.content_type == "text/html; charset=utf-8"
                @test occursin("Error: internal_server_error: validate client err:oauth client not found",
                    page.body)

                # Markup in the redirect is shown as text, never as HTML.
                err, page = denied("error" => "internal_server_error",
                    "error_description" => "client not found <script>alert(1)</script>")
                @test err.message ==
                    "OAuth authorization failed: internal_server_error: client not found <script>alert(1)</script>"
                @test occursin("client not found &lt;script&gt;alert(1)&lt;/script&gt;", page.body)
                @test !occursin("<script>", page.body)
                err, page = denied("error" => "<img src=x onerror=alert(1)>\"'&")
                @test occursin("&lt;img src=x onerror=alert(1)&gt;&quot;&#39;&amp;", page.body)
                @test !occursin("<img", page.body)

                # Without a description the message is the bare error code.
                err, page = denied("error" => "access_denied")
                @test err.message == "OAuth authorization failed: access_denied"
                err, page = denied("error" => "access_denied", "error_description" => "")
                @test err.message == "OAuth authorization failed: access_denied"

                # Terminal and log safety: no control characters, bounded length.
                err, page = denied("error" => "bad\e[31m", "error_description" => "line1\r\nline2")
                @test err.message == "OAuth authorization failed: bad [31m: line1  line2"
                @test !any(iscntrl, err.message)
                @test !any(iscntrl, replace(page.body, "\n" => ""))
                err, page = denied("error" => "e"^600, "error_description" => "d"^600)
                @test err.message == "OAuth authorization failed: " * "e"^512 * "…: " * "d"^512 * "…"
                @test isempty(seen)
            end
        end
    finally
        close(server)
    end
end

@testset "v5.5.0 TLS trust and shared clients" begin
    HC = LongBridge.HttpClient
    # The SDK pins no root set of its own: HTTP.jl's default TLS configuration
    # verifies against `NetworkOptions.ca_roots_path()`, i.e. the operating
    # system's bundle on Linux/BSD, or whatever `SSL_CERT_FILE` /
    # `JULIA_SSL_CA_ROOTS_PATH` names.
    @test isnothing(HC.HTTP_TRANSPORT.tls_config)
    # One process-wide client serves REST, OAuth token requests and WebSocket
    # handshakes; nothing is rebuilt per connection or per token refresh.
    @test HC.HTTP_CLIENT.transport === HC.HTTP_TRANSPORT
    @test HC.OAUTH_REQUEST_KW.client === HC.HTTP_CLIENT
    @test HC.TOKEN_REQUEST_KW.client === HC.HTTP_CLIENT
end
