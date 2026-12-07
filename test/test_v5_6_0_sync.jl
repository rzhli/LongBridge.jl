using Test, Base64, Dates, HTTP, JSON, Logging, LongBridge
using DecFP: Dec128
using LongBridge.TradeProtocol: MultiLegStrategy, SubmitMultiLegOrderLeg, SubmitMultiLegOrderOptions
using LongBridge.Utils: construct

function _v560_token(claims)
    payload = rstrip(replace(base64encode(JSON.json(claims)), '+' => '-', '/' => '_'), '=')
    "fixture.$payload.signature"
end

@testset "v5.6.0 redeemable cash and business segments" begin
    cash = Dict("withdraw_cash" => "1", "available_cash" => "2", "frozen_cash" => "3",
        "settling_cash" => "4", "currency" => "HKD")
    @test construct(CashInfo, JSON.parse(JSON.json(cash))).redemption_cash === 0.0
    for (value, expected) in (("19.75", 19.75), (12, 12.0), ("", 0.0), (nothing, 0.0))
        item = construct(CashInfo, JSON.parse(JSON.json(merge(cash, Dict("redemption_cash" => value)))))
        @test item.redemption_cash === expected
        @test item.available_cash == 2.0
        @test occursin("Redeemable: $expected", sprint(show, item))
    end
    @test CashInfo(1, 2, 3, 4, Currency.HKD).redemption_cash === 0.0

    result = construct(BusinessSegments, JSON.parse("""{
      "date":"20250930", "report_txt":"2026.Q2", "fp_start":"2025.07.01", "fp_end":"2025.09.30",
      "rpt_date":"2025.08.13", "total":"100", "currency":"HKD", "yoy":"-1%",
      "business":[{"name":"Services","percent":"40%","value":"40","id":"s1","yoy":"3%"}],
      "regionals":[{"name":"AP","percent":"50%","value":"50","id":"ap","yoy":"4%"}]
    }"""))
    @test (result.date, result.report_txt, result.fp_start, result.fp_end, result.yoy) ==
        ("20250930", "2026.Q2", "2025.07.01", "2025.09.30", "-1%")
    @test (!hasproperty(result, :rpt_date) && result.currency == "HKD" && result.total == "100")
    business, regional = only(result.business), only(result.regionals)
    @test (business.name, business.percent, business.value, business.id, business.yoy) ==
        ("Services", "40%", "40", "s1", "3%")
    @test (regional.name, regional.percent, regional.value, regional.id, regional.yoy) ==
        ("AP", "50%", "50", "ap", "4%")
    empty_result = construct(BusinessSegments, JSON.parse("""{"business":null,"regionals":null}"""))
    @test isempty(empty_result.business) && isempty(empty_result.regionals)
    @test isempty(empty_result.report_txt) && isempty(empty_result.yoy)
    @test isempty(BusinessSegmentItem("Old", "2%").value)
    @test isempty(BusinessSegments("", "", "", BusinessSegmentItem[]).regionals)
end

@testset "v5.6.0 account record decoders" begin
    card = construct(BankCard, JSON.parse("""{
      "id": 42, "status": "2.0", "witness_state": 1.5, "bind_state": 92, "support_witness": "2",
      "created_at": "1735689600000", "routing_secret":"not returned",
      "auth_list": [{"status":1,"is_support":"TRUE","max_amount":"0.00","daily_max_count":"0",
      "expiry_date":"9999-12-31T00:00:00Z","flow_id":9,"long_term_valid":1},
      {"status":2,"max_amount":"1234567890.123456789","daily_max_count":"12",
      "expiry_date":"2026-01-02T08:30:00.100+08:00"}, {"status":false,"expiry_date":"2026-02-30T00:00:00Z"}]
    }"""))
    @test card.id == "42"
    @test card.status === BankCardStatus.Verified && card.status_raw === Int32(2)
    @test card.witness_state === BankCardWitnessState.Unknown && card.witness_state_raw === nothing
    @test card.bind_state === BankCardBindState.Unknown && card.bind_state_raw === Int32(92)
    @test card.support_witness && card.created_at == DateTime(2025)
    @test !hasproperty(card, :routing_secret)
    first_auth, second_auth, third_auth = card.auth_list
    @test first_auth.status === AuthorizationStatus.Authorized
    @test first_auth.flow_id == "9" && first_auth.is_support && first_auth.long_term_valid
    @test isnothing(first_auth.expiry_date) && isnothing(first_auth.max_amount) && isnothing(first_auth.daily_max_count)
    @test second_auth.expiry_date == DateTime(2026, 1, 2, 0, 30)
    @test second_auth.max_amount == parse(Dec128, "1234567890.123456789")
    @test second_auth.daily_max_count === Int64(12)
    @test third_auth.status === AuthorizationStatus.Unknown && isnothing(third_auth.expiry_date)

    transfer = construct(StockTransferOut, JSON.parse("""{
      "state":"Processing", "state_code":"1", "broker_id":123, "name_en":"Broker", "code":"BR",
      "app_state":"noticed", "created_at":"0", "cancel_at":-2006054656,
      "stocks":[{"state": 1, "state_code_raw":66, "amount":"100.5","cost":"bad"}, {"state_code":"99"}]
    }"""))
    @test transfer.state == "Processing" && transfer.state_code === StockTransferOutState.Processing
    @test (transfer.broker_id, transfer.broker_en, transfer.broker_code) == ("123", "Broker", "BR")
    @test transfer.app_state == APP_STATE_NOTICED && isnothing(transfer.created_at) && isnothing(transfer.cancel_at)
    @test transfer.stocks[1].state_code === TransferStockState.Succeeded
    @test transfer.stocks[1].state_code_raw == 66 && transfer.stocks[1].amount == parse(Dec128, "100.5")
    @test isnothing(transfer.stocks[1].cost)
    @test transfer.stocks[2].state_code === TransferStockState.Unknown && transfer.stocks[2].state_code_raw == 99

    rewards = construct(RewardRecordsResponse, JSON.parse("""{"total":"4", "list":[
      {"reward_type":3,"cash":{"amount":"9.25","status":"12","send_time":1735689600.9},"card":{}},
      {"card":{"title":"Coupon","card_status":"5","deliver_status":78}},
      {"cash":[],"prize":{"prize_type":"8.0","exit_status":"1.5"}},
      {"reward_type":3}]}
    """))
    @test rewards.total == 4
    cash, card_reward, prize, other = rewards.list
    @test cash.reward_type === RewardType.Cash && cash.reward_type_raw == 3 && cash.detail_kind === RewardDetailKind.Cash
    @test cash.amount == parse(Dec128, "9.25") && cash.send_time == DateTime(2025) && cash.status === RewardStatus.Issued
    @test card_reward.reward_type === RewardType.Coupon && card_reward.card_status === CouponStatus.Processing
    @test card_reward.deliver_status === RewardDeliverStatus.Unknown && card_reward.deliver_status_raw == 78
    @test prize.reward_type === RewardType.Gift && prize.prize_type == 8 && prize.exit_status == 0
    @test other.reward_type === RewardType.Task && other.detail_kind === RewardDetailKind.None

    page = construct(CouponsResponse, JSON.parse("""{
      "top_list":[null, {"card_type":"commission","end_time":"4102444800","trade_sessions":["RTH",2],
      "commission":{"bz_types":["StockTrade","bogus",77,null,"3.0"],"unlimited":"ByRatePer","amount_limit":"25","superposition":1}}],
      "list":[{"card_status":100,"quote":{"investor_type":"INVESTOR_TYPE_PROFESSIONAL"},
      "fundamental":{"investor_type":"15"}, "stock_fragment":{"underlying_type":"ETF","amounts":{"HKD":2,"USD":"1.20"}}}],
      "bottom_list":[{"card_type":"coffee_coupon","no_expiry":"1","coffee_coupon":{"store_id_list":["10",null],
      "store_list":[null,{"store_id":"10","store_name":"Shop"}]}},{"commission":[]}],"total":"3","expired_count":4
    }"""))
    @test page.total == 3 && page.expired_count == 4
    commission_card = only(page.top_list)
    @test commission_card.no_expiry && isnothing(commission_card.end_time)
    @test commission_card.trade_sessions == ["RTH", "2"] && isnothing(commission_card.cash)
    @test commission_card.commission.bz_types == [CouponTargetType.Stock, CouponTargetType.Unknown, CouponTargetType.Etf]
    @test commission_card.commission.bz_types_raw == [0, 77, 3]
    @test commission_card.commission.unlimited === CommissionUnlimitedType.ByRatePer
    @test commission_card.commission.unlimited_raw == 7 && commission_card.commission.amount_limit == 25
    @test commission_card.commission.superposition
    typed = only(page.list)
    @test typed.card_status === CouponStatus.Unknown && typed.card_status_raw == 100
    @test typed.quote.investor_type === QuoteInvestorType.Professional && typed.quote.investor_type_raw == 2
    @test typed.fundamental.investor_type === QuoteInvestorType.Unknown && typed.fundamental.investor_type_raw == 15
    @test typed.stock_fragment.underlying_type === CouponTargetType.Etf
    @test typed.stock_fragment.amounts == Dict("HKD" => "2", "USD" => "1.20")
    @test page.bottom_list[1].no_expiry && page.bottom_list[1].coffee_coupon.store_id_list == [10, 0]
    @test only(page.bottom_list[1].coffee_coupon.store_list).store_name == "Shop"
    @test isnothing(page.bottom_list[2].commission)

    deposit = construct(Deposit, JSON.parse("""{"vouchers":[{"redacted":"fixture"},{}],"state_code": "1","can_cancel":"-1"}"""))
    @test deposit.voucher_count == 2 && !hasproperty(deposit, :vouchers)
    @test deposit.state_code === DepositState.Credited && deposit.can_cancel
    @test construct(Deposit, JSON.parse("""{"voucher_count":"3"}""")).voucher_count == 3
    withdrawal = construct(Withdrawal, JSON.parse("""{"state":4,"state_description":"Remitted","raw_state":4,"fee":"1.20"}"""))
    @test withdrawal.state_code === WithdrawalState.Remitted && withdrawal.state_code_raw == 4
    @test withdrawal.state_description == "Remitted" && withdrawal.raw_state == "4"
    @test withdrawal.fee == parse(Dec128, "1.20")
end

@testset "v5.6.0 account channel claim" begin
    channel = LongBridge.Asset._account_channel
    @test channel(_v560_token(Dict("ac" => " ap-test ", "account_channel" => "unused"))) == "ap-test"
    @test channel("Bearer " * _v560_token(Dict("ac" => "", "sub" => "{\"account_channel\":\"nested\"}",
        "account_channel" => "top"))) == "nested"
    @test channel(_v560_token(Dict("sub" => "bad", "account_channel" => "top"))) == "top"
    @test channel(_v560_token(Dict("ac" => 1, "sub" => "not-json"))) == "lb"
    for token in ("opaque-token", "bad.!.sig", "bad.a.sig", _v560_token([1]), "bad._w.sig")
        @test isnothing(channel(token))
    end
end

@testset "v5.6.0 AssetContext routes" begin
    token = _v560_token(Dict("ac" => "lb-test"))
    _v550_with_gateway(; token) do trade, seen, respond
        cfg = trade.inner.config
        ctx = AssetContext(cfg)
        coupon_id = repeat("FA", 16)
        start_at, end_at = DateTime(2025), DateTime(2025, 1, 2)
        expected_times = (string(Int(datetime2unix(start_at))), string(Int(datetime2unix(end_at))))
        responses = Dict{String,Any}(
            "/v2/account/bank-cards" => (; list = [(; id = 100)]),
            "/v1/account/edda-status" => (; list = [(; status = "1", flow_id = 3)]),
            "/v1/account/stock-transfers/in" => (; records = [(; state_code = 5)], total = "1"),
            "/v1/account/stock-transfers/out" => (; records = [(; state_code = 1)]),
            "/v1/account/rewards" => (; list = nothing, total = "0"),
            "/v1/account/cards" => (; list = [(; card_id = coupon_id)]),
            "/v1/account/card-orders" => (; orders = [(; order_id = 2)]),
            "/v1/account/deposits" => (; items = fill((; id = 3), 20), total = 999),
            "/v1/account/withdrawals" => (; list = fill((; id = 4), 50), total = "900"),
        )
        respond[] = req -> (0, responses[req.path])
        check_request = function (path, query; send_channel = true)
            request = last(seen)
            @test request.method == "GET" && request.path == path && request.region == "ap"
            expected = Dict{String,String}(query)
            send_channel && (expected["account_channel"] = "lb-test")
            @test Dict(request.query) == expected
        end

        @test only(bank_cards(ctx)).id == "100"
        check_request("/v2/account/bank-cards", ["from_app_page" => "cards"])
        @test only(edda_applications(ctx, " 100 ", " hkd ")).flow_id == "3"
        check_request("/v1/account/edda-status", ["card_id" => "100", "currency" => "HKD"])
        responses["/v1/account/edda-status"] = (; status = 3, flow_id = "legacy")
        @test only(edda_applications(ctx, "100", "USD")).flow_id == "legacy"
        responses["/v1/account/edda-status"] = (; status = 3, list = nothing)
        @test isempty(edda_applications(ctx, "100", "USD"))

        inbound_options = GetStockTransfersInOptions(market = " hk ", state = StockTransferInState.Processing,
            start = start_at, end_ = end_at, page = 2, size = 10)
        inbound = stock_transfers_in(ctx, inbound_options)
        @test only(inbound.records).state_code === StockTransferInState.Processing && inbound.total == 1
        check_request("/v1/account/stock-transfers/in", ["market" => "HK", "state" => "5",
            "start" => expected_times[1], "end" => expected_times[2], "page" => "2", "size" => "10"])
        @test only(stock_transfers_out(ctx, GetStockTransfersOutOptions(state = StockTransferOutState.Processing))).state_code ===
            StockTransferOutState.Processing
        check_request("/v1/account/stock-transfers/out", ["state" => "1"])
        stock_transfers_out(ctx, GetStockTransfersOutOptions(state = StockTransferOutState.Unknown))
        check_request("/v1/account/stock-transfers/out", ["state" => "-1"])
        @test_throws MethodError stock_transfers_out(ctx, inbound_options)

        @test isempty(reward_records(ctx, GetRewardRecordsOptions(page = 2, page_size = 30, reward_type = RewardType.Cash)).list)
        check_request("/v1/account/rewards", ["current" => "2", "page_size" => "30", "reward_type" => "0"])
        reward_records(ctx, GetRewardRecordsOptions(reward_type = RewardType.Unknown))
        check_request("/v1/account/rewards", [])
        @test only(coupons(ctx).list).card_id == coupon_id
        check_request("/v1/account/cards", ["card_status" => "-1"])
        coupons(ctx, GetCouponsOptions(expired = true, page = 2, page_size = 5, card_type = "cash"))
        check_request("/v1/account/cards", ["card_status" => "2", "current" => "2", "page_size" => "5", "card_type" => "cash"])
        for (kind, wire) in ((CouponOrderType.Locked, "locked"), (CouponOrderType.Settled, "settled"))
            @test only(coupon_orders(ctx, " $coupon_id ", kind)).order_id == "2"
            check_request("/v1/account/card-orders", ["card_id" => coupon_id, "order_type" => wire]; send_channel = false)
        end

        deposit = deposits(ctx, GetDepositsOptions(size = 100, page = 2,
            states = [DepositState.Processing, DepositState.Unknown, DepositState.Failed],
            currencies = [" hkd ", "", "usd"], start = start_at, end_ = end_at))
        @test length(deposit.items) == 20 && deposit.has_more && !hasproperty(deposit, :total)
        check_request("/v1/account/deposits", ["size" => "20", "page" => "2", "states" => "0,2",
            "currencies" => "HKD,USD", "from_date" => expected_times[1], "to_date" => expected_times[2]])
        responses["/v1/account/deposits"] = (; items = [(; id = 3)])
        @test !deposits(ctx, GetDepositsOptions(size = 0, states = [DepositState.Unknown])).has_more
        check_request("/v1/account/deposits", ["size" => "20"])
        @test deposits(ctx, GetDepositsOptions(size = 1)).has_more
        check_request("/v1/account/deposits", ["size" => "1"])
        withdrawal = withdrawals(ctx, GetWithdrawalsOptions(size = 99, page = 4, start = start_at, end_ = end_at))
        @test length(withdrawal.list) == 50 && withdrawal.has_more && withdrawal.total == 900
        check_request("/v1/account/withdrawals", ["size" => "50", "page" => "4", "begin" => expected_times[1], "end" => expected_times[2]])
        responses["/v1/account/withdrawals"] = (; list = nothing, total = "900", has_more = true)
        @test !withdrawals(ctx, GetWithdrawalsOptions(size = -1)).has_more
        check_request("/v1/account/withdrawals", ["size" => "20"])

        request_count = length(seen)
        @test_throws ArgumentError edda_applications(ctx, coupon_id, "HKD")
        @test_throws ArgumentError edda_applications(ctx, "１２３", "HKD")
        @test_throws ArgumentError coupon_orders(ctx, "100", CouponOrderType.Locked)
        @test length(seen) == request_count

        handle = OAuthHandle("fixture", UInt16(0), OAuthToken("fixture", token, nothing, UInt64(floor(time())) + 7200))
        oauth_cfg = Config.from_oauth(handle; http_url = cfg.http_url)
        @test only(bank_cards(AssetContext(oauth_cfg))).id == "100"
        check_request("/v2/account/bank-cards", ["from_app_page" => "cards"])
        cfg.access_token = "opaque-token"
        bank_cards(ctx)
        check_request("/v2/account/bank-cards", ["from_app_page" => "cards"]; send_channel = false)

        respond[] = _ -> (8675309, nothing)
        @test_throws LongBridgeError bank_cards(ctx)
        respond[] = _ -> (0, nothing)
        @test_throws ArgumentError bank_cards(ctx)

        cfg.access_token = "us_fixture"
        handle.token = OAuthToken("fixture", cfg.access_token, nothing, UInt64(floor(time())) + 7200)
        request_count = length(seen)
        with_logger(NullLogger()) do
            for restricted_ctx in (ctx, AssetContext(oauth_cfg))
                for (query, args) in ((bank_cards, ()), (edda_applications, ("100", "HKD")),
                    (stock_transfers_in, ()), (stock_transfers_out, ()), (reward_records, ()),
                    (coupons, ()), (coupon_orders, (coupon_id, CouponOrderType.Locked)),
                    (deposits, ()), (withdrawals, ()))
                    err = try
                        query(restricted_ctx, args...)
                        nothing
                    catch err
                        err
                    end
                    @test err isa LongBridgeError && err.code == 403
                end
            end
        end
        @test length(seen) == request_count
    end
end

@testset "v5.6.0 grid, multi-leg and fund wire format" begin
    _v550_with_gateway() do trade, seen, respond
        grid = GridContext(trade.inner.config)
        fund = FundContext(trade.inner.config)
        respond[] = _ -> (0, Dict("order_id" => "1", "funds" => []))
        options = SubmitGridOrderOptions(symbol = "00700.HK", settlement_currency = "HKD",
            grid_trading_rule = GridTradeRule())
        @test grid_submit(grid, options).order_id == "1"
        @test last(seen).path == "/v1/gridtrading/submit" && last(seen).body.symbol == "700.HK"
        @test options.symbol == "00700.HK"
        for (symbol, wire) in (("00700.HK", "700.HK"), ("000001.SZ", "000001.SZ"))
            grid_list(grid, GetGridOrdersOptions(symbol = symbol))
            @test last(seen).path == "/v1/gridtrading/list" && Dict(last(seen).query)["symbol"] == wire
            grid_symbol_info(grid, symbol)
            @test last(seen).path == "/v1/orders/info" && Dict(last(seen).query)["symbol"] == wire
        end
        grid_list(grid)
        @test !haskey(Dict(last(seen).query), "symbol")
        legs = [SubmitMultiLegOrderLeg(symbol = "00700.HK", ratio_quantity = 1),
            SubmitMultiLegOrderLeg(symbol = "000001.SZ", ratio_quantity = 2)]
        option_order = SubmitMultiLegOrderOptions(side = OrderSide.Buy, order_type = OrderType.LO,
            submitted_quantity = 1, strategy = MultiLegStrategy.VerticalCallSpread, legs = legs)
        @test submit_multileg(trade, option_order).order_id == "1"
        @test last(seen).path == "/v1/trade/order/multileg"
        @test getproperty.(last(seen).body.legs, :symbol) == ["700.HK", "000001.SZ"]
        @test legs[1].symbol == "00700.HK"

        funds(fund, GetFundsOptions(filter = """{"currency":["USD"]}"""))
        @test last(seen).body.filter.currency == ["USD"]
        request_count = length(seen)
        @test_throws Exception funds(fund, GetFundsOptions(filter = "{\"currency\":["))
        @test length(seen) == request_count
    end
end
