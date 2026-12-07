using Test, Base64, Dates, HTTP, JSON, Logging, LongBridge
using LongBridge.Utils: construct

const _Client570 = LongBridge.Client
const _Policy570 = LongBridge.RequestPolicy

function _v570_token(claims; urlsafe = true, padded = false)
    payload = base64encode(JSON.json(claims))
    urlsafe && (payload = replace(payload, '+' => '-', '/' => '_'))
    padded || (payload = rstrip(payload, '='))
    "fixture.$payload.signature"
end

function _v570_oauth(base_url, token; client_id = "")
    expiry = UInt64(floor(time())) + 7200
    handle = OAuthHandle(client_id, UInt16(0), OAuthToken(client_id, token, nothing, expiry))
    from_oauth(handle; http_url = base_url)
end

function _v570_with_gateway(f)
    seen = NamedTuple[]
    server = HTTP.serve!("127.0.0.1", 0; listenany = true) do req
        uri = HTTP.URI(req.target)
        path = String(uri.path)
        push!(seen, (; path, query = Dict(HTTP.URIs.queryparampairs(uri)),
            auth = HTTP.header(req, "authorization"),
            api_key = HTTP.header(req, "x-api-key", "<absent>"),
            signature = HTTP.header(req, "x-api-signature", "<absent>")))
        data = if path == "/v2/account/bank-cards"
            (; list = [(; bind_state = 2, bind_fail_reason = "Name mismatch")])
        elseif path == "/v1/account/stock-transfers/in"
            (; records = [(; agree_at = "1735689600000", refuse_at = "0", cancel_at = "2025-01-02T00:00:00Z")])
        elseif path == "/v1/account/stock-transfers/out"
            (; records = [])
        elseif path == "/v1/signals"
            (; signals = [(; id = "fixture")], total = 1)
        elseif path == "/v1/signals/fixture"
            (; signal = (; id = "fixture"))
        elseif path == "/v1/facts/security_facts"
            (; facts = [])
        else
            (;)
        end
        body = JSON.json((; code = 0, message = "", data))
        HTTP.Response(200, ["Content-Type" => "application/json"]; body)
    end
    try
        f("http://127.0.0.1:$(HTTP.port(server))", seen)
    finally
        close(server)
    end
end

@testset "v5.7.0 shared account-channel decoding" begin
    channel = _Policy570.account_channel
    for urlsafe in (false, true), padded in (false, true)
        token = _v570_token((; ac = " lb_sg ", note = "\uffff! "); urlsafe, padded)
        payload = split(token, '.')[2]
        @test occursin(urlsafe ? '-' : '+', payload) || occursin(urlsafe ? '_' : '/', payload)
        @test channel("Bearer $token") == "lb_sg"
    end
    token = _v570_token((; ac = "", sub = "{\"account_channel\":\"lb_us\"}", account_channel = "lb_hk"))
    @test channel(token) == "lb_us"
    @test channel(_v570_token((; account_channel = "LB_HK"))) == "LB_HK"
    @test channel(_v570_token((;))) == "lb"
    @test channel("opaque") === nothing
    @test channel("fixture.bad!data.signature") === nothing
    @test channel("fixture.===.signature") === nothing
    @test channel("") === nothing
    @test channel(_v570_token([1])) === nothing
    @test _Policy570.is_hong_kong_account(_v570_token((; ac = "lb")))
    @test _Policy570.is_hong_kong_account(_v570_token((; ac = " LB_HK ")))
    @test !_Policy570.is_hong_kong_account(_v570_token((; ac = "lb_sg")))
    # ASCII-only case comparison: Kelvin sign U+212A must not fold to ASCII 'k'.
    @test !_Policy570.is_hong_kong_account(_v570_token((; ac = string("lb_h", Char(0x212a)))))
end

@testset "v5.7.0 request path policy" begin
    path_matches = _Policy570.is_signals_path
    for path in ("/v1/signals", "/v1/SIGNALS/fixture", "//v1/signals/", "/v1/./signals",
        "/v1/%2e/signals", "/v1/%2573ignals", "/v1%2fsignals", "/v1\\signals",
        "/v1%5Csignals", "/v1/signals%2F", "/v1/signals/x%2F..%2F..",
        "/v1/%252Fsignals/../signals", "/v1/signals?x=1", "/v1/signals#f",
        "/v1/sig\tnals", "/v1/sig\r\nnals", "/v1/signals;name=value",
        "/v1/other/../signals", "/v1/%73ignals/%ff", "/v1/signals/%e4%b8%ad%e6%96%87")
        @test path_matches(path)
    end
    for path in ("/v1/signals-guide", "/v1/facts/security_facts", "/v1/unrelated?path=/v1/signals",
        "/v1/%ff%73ignals", "/v1/%c0%afsignals", "/v1/other/%ff", "/v1/%c3%a9")
        @test !path_matches(path; wire = true)
    end
    for path in ("/v1/signals/..;/fixture", "/v1/signals/%20../fixture", "/v1/signals/child/../..")
        @test path_matches(path; wire = true)
    end
    base = "https://example.test/api"
    url = _Policy570.request_url(base, "/v1/check", "symbol=00700.HK")
    @test (url.host, url.path, url.query) == ("example.test", "/api/v1/check", "symbol=00700.HK")
    for path in ("", "missing-slash", ":443/v1/check", "@other.example.test/v1/check", "https://other.example.test/v1/check")
        err = try
            _Policy570.request_url(base, path, "")
            nothing
        catch err
            err
        end
        @test err isa InvalidRequestPath && err.path == path && err.base_url == base
    end
    for base in ("not-a-url", "https:///no-host", "http://example.test:65536", "ftp://example.test")
        @test_throws InvalidRequestPath _Policy570.request_url(base, "/v1/check", "")
    end
end

@testset "v5.7.0 authentication and signal guard at the HTTP boundary" begin
    _v570_with_gateway() do base, seen
        facts_opts = SecurityFactsOptions(symbol = "AAPL.US")
        failure = LongBridgeError(SIGNALS_NOT_AVAILABLE_CODE, SIGNALS_NOT_AVAILABLE_MESSAGE)
        @test failure.code == -403001
        @test failure.message == "signals are not available for this account. There is no alternative; do not retry."
        for token in ("opaque", _v570_token((;)), _v570_token((; ac = "lb")),
            _v570_token((; ac = " LB_HK ")), _v570_token((; sub = "{\"account_channel\":\"lb_hk\"}")))
            cfg = Settings("fixture", "secret", token, DateTime(2099); http_url = base)
            with_logger(NullLogger()) do
                @test_throws failure signals(SignalContext(cfg))
                @test_throws failure signal(SignalContext(cfg), "fixture")
                @test_throws failure signal(SignalContext(cfg), "unusable/../..")
                @test_throws failure _Client570.http_get(cfg, "/v1/%2573ignals")
                @test_throws failure _Client570.http_get(cfg, "/v1/%73ignals/%ff")
                @test_throws failure _Client570.http_get(cfg, "/v1/sig\tnals")
                @test_throws failure _Client570.http_get(cfg, "/v1/sig\r\nnals")
                @test_throws failure _Client570.http_get(cfg, "/v1/signals/..;/fixture")
                @test_throws failure _Client570.http_get(_v570_oauth(base * "/", token), "/v1/signals")
                @test_throws failure _Client570.http_get(_v570_oauth(base * "/v1", token), "/signals")
                @test_throws failure _Client570.http_post(cfg, "/v1/signals")
                @test_throws failure _Client570.http_put(cfg, "/v1/signals")
                @test_throws failure _Client570.http_delete(cfg, "/v1/signals")
            end
        end
        @test isempty(seen)

        invalid_base_cfg = _v570_oauth("not-a-url", "opaque")
        with_logger(NullLogger()) do
            @test_throws InvalidRequestPath _Client570.http_get(invalid_base_cfg, "/v1/signals")
            @test_throws failure signals(SignalContext(invalid_base_cfg))
        end
        @test isempty(seen)

        for channel in ("lb_sg", "lbsg", "lbus", "lb_us", "us_lb_apex", "lb_papertrading")
            token = _v570_token((; ac = channel))
            cfg = _v570_oauth(base, token)
            ctx = SignalContext(cfg)
            @test only(signals(ctx).signals).id == "fixture"
            @test signal(ctx, "fixture").id == "fixture"
            @test seen[end].auth == "Bearer $token" && seen[end].api_key == "<absent>"
            @test seen[end].signature == "<absent>"
        end

        cfg = _v570_oauth(base, "opaque"; client_id = "oauth-client")
        @test isempty(security_facts(SignalContext(cfg), facts_opts))
        @test (seen[end].api_key, seen[end].auth) == ("oauth-client", "Bearer opaque")
        cfg = Settings("apikey", "secret", "opaque", DateTime(2099); http_url = base)
        @test isempty(security_facts(SignalContext(cfg), facts_opts))
        @test (seen[end].api_key, seen[end].auth) == ("apikey", "opaque")
        @test startswith(seen[end].signature, "HMAC-SHA256 ")

        request_count = length(seen)
        for token in ("opaque", _v570_token((; ac = "lb_sg")))
            cfg = _v570_oauth(base, token)
            with_logger(NullLogger()) do
                @test_throws InvalidRequestPath _Client570.http_get(cfg, "v1/check")
                @test_throws InvalidRequestPath _Client570.http_get(cfg, ":443/v1/check")
                @test_throws InvalidRequestPath _Client570.http_get(cfg, "@other.example.test/v1/check")
            end
        end
        @test length(seen) == request_count
    end
end

@testset "v5.7.0 account changes and valuation deprecation" begin
    empty = JSON.parse("{}")
    card = construct(BankCard, empty)
    @test card.bind_fail_reason == ""
    @test BankCard(ntuple(index -> getfield(card, index), 24)...).bind_fail_reason == ""
    incoming = construct(StockTransferIn, empty)
    @test all(isnothing, (incoming.agree_at, incoming.refuse_at, incoming.cancel_at))
    @test isnothing(StockTransferIn(ntuple(index -> getfield(incoming, index), 20)...).agree_at)
    incoming = construct(StockTransferIn, JSON.parse("""{"agree_at":-7,"refuse_at":"1970-01-01T00:00:00Z","cancel_at":"0"}"""))
    @test all(isnothing, (incoming.agree_at, incoming.refuse_at, incoming.cancel_at))

    _v570_with_gateway() do base, seen
        token = _v570_token((; ac = "lb_sg"); urlsafe = false, padded = true)
        cfg = _v570_oauth(base, token)
        ctx = AssetContext(cfg)
        @test only(bank_cards(ctx)).bind_fail_reason == "Name mismatch"
        @test seen[end].query["account_channel"] == "lb_sg"
        inbound = only(stock_transfers_in(ctx).records)
        @test inbound.agree_at == DateTime(2025)
        @test inbound.refuse_at === nothing
        @test inbound.cancel_at == DateTime(2025, 1, 2)
        @test seen[end].query["state"] == "-1"
        stock_transfers_in(ctx, GetStockTransfersInOptions(state = StockTransferInState.Submitted))
        @test seen[end].query["state"] == "0"
        stock_transfers_in(ctx, GetStockTransfersInOptions(state = StockTransferInState.Unknown))
        @test seen[end].query["state"] == "-1"
        stock_transfers_out(ctx)
        @test seen[end].query["state"] == "-1"
        stock_transfers_out(ctx, GetStockTransfersOutOptions(state = StockTransferOutState.Unknown))
        @test seen[end].query["state"] == "-1"

        fundamental = FundamentalContext(cfg)
        distribution = @test_deprecated r"industry_valuation_dist is deprecated" industry_valuation_dist(fundamental, "700.HK")
        @test distribution isa IndustryValuationDist
        @test seen[end].path == "/v1/quote/industry-valuation-distribution"
        @test industry_valuation(fundamental, "700.HK") isa IndustryValuationList
        @test seen[end].path == "/v1/quote/industry-valuation-comparison"
    end
end
