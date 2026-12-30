using Test, Dates, JSON, Logging, LongBridge

@testset "v5.9.0 OutsideRTH wire values" begin
    for (number, mode, wire) in (
        (1, OutsideRTH.RTH_ONLY, "RTH_ONLY"),
        (2, OutsideRTH.ANY_TIME, "ANY_TIME"),
        (3, OutsideRTH.OVERNIGHT, "OVERNIGHT"),
        (4, OutsideRTH.OptionPreMarket, "OPTION_PRE_MARKET"),
        (5, OutsideRTH.PreMarketAndOvernight, "PRE_MARKET_AND_OVERNIGHT"),
    )
        @test Int(mode) == number
        @test JSON.parse(JSON.json(wire), OutsideRTH.T) === mode
        @test JSON.lift(OutsideRTH.T, Symbol(wire)) === mode
        @test JSON.json(mode) == JSON.json(wire)
        @test LongBridge.Trade._outside_rth_str(mode) == wire
    end
    @test Int(OutsideRTH.UnknownOutsideRth) == 0
    @test JSON.parse("\"FUTURE_SESSION\"", OutsideRTH.T) === OutsideRTH.UnknownOutsideRth
    @test LongBridge.Trade._outside_rth_str(OutsideRTH.UnknownOutsideRth) == "UNKNOWN"
end

@testset "v5.9.0 option sessions in orders and attached orders" begin
    mode = OutsideRTH.PreMarketAndOvernight
    wire = "PRE_MARKET_AND_OVERNIGHT"
    _v550_with_gateway() do ctx, seen, respond
        attached = SubmitAttachedParams(attached_order_type = AttachedOrderType.StopLoss, activate_rth = mode)
        submit_order(ctx, SubmitOrderOptions(symbol = "AAPL.US", order_type = OrderType.LO,
            side = OrderSide.Buy, submitted_quantity = 1, time_in_force = TimeInForceType.Day,
            outside_rth = mode, attached_params = attached))
        @test seen[end].body.outside_rth == wire
        @test seen[end].body.attached_params.activate_rth == wire
        replace_order(ctx, ReplaceOrderOptions(order_id = "test-order", submitted_quantity = 1,
            attached_params = ReplaceAttachedParams(attached_order_type = AttachedOrderType.StopLoss,
                activate_rth = mode)))
        @test seen[end].body.attached_params.activate_rth == wire

        parent = _attached_parent_fixture()
        child = _attached_fixture()
        parent["outside_rth"] = wire
        child["activate_rth"] = wire
        child["force_only_rth"] = wire
        parent["attached_orders"] = [child]
        respond[] = request -> (0, request.path == "/v1/trade/order" ? parent : (; orders = [parent]))
        for query in (today_orders, history_orders)
            orders = query(ctx)
            @test only(orders[!, "Outside RTH"]) === mode
            @test only(orders[1, "Attached Orders"]).activate_rth === mode
        end
        detail = order_detail(ctx, "test-order")
        @test detail.outside_rth === mode
        @test only(detail.attached_orders).activate_rth === mode
        @test only(detail.attached_orders).force_only_rth === mode
        respond[] = _ -> (0, (; orders = []))
        for query in (today_orders, history_orders)
            @test eltype(query(ctx)[!, "Outside RTH"]) === OutsideRTH.T
        end
    end
end

@testset "v5.9.0 token app ID" begin
    app_id = LongBridge.RequestPolicy.app_id
    for urlsafe in (false, true), padded in (false, true)
        token = _v570_token((; sub = JSON.json((; app_id = " LongBridge \t")),
            app_id = "longbridge_sg", note = "\uffff! "); urlsafe, padded)
        @test app_id("Bearer $token") == "LongBridge"
    end
    for sub in ("invalid", "[]", (; app_id = "ignored"), "{}", "{\"app_id\":1}", "{\"app_id\":\" \"}")
        @test app_id(_v570_token((; sub, app_id = " longbridge_sg "))) == "longbridge_sg"
    end
    for token in ("opaque", _v570_token([1]), _v570_token((; ac = "lb_papertrading")),
        _v570_token((; app_id = 1)), _v570_token((; sub = "{\"app_id\":\" \"}", app_id = "")))
        @test app_id(token) === nothing
    end
end

@testset "v5.9.0 Hong Kong paper-trading signal policy" begin
    paper = "lb_papertrading"
    hk_subject = JSON.json((; account_channel = paper, app_id = "longbridge"))
    sg_subject = JSON.json((; account_channel = paper, app_id = "longbridge_sg"))
    _v570_with_gateway() do base, seen
        failure = LongBridgeError(SIGNALS_NOT_AVAILABLE_CODE, SIGNALS_NOT_AVAILABLE_MESSAGE)
        for claims in ((; sub = hk_subject, app_id = "longbridge_sg"),
            (; ac = "  LB_PaperTrading_Test ", app_id = " LONGbridge "),
            (; account_channel = paper, app_id = "longbridge"),
            (; sub = JSON.json((; account_channel = paper, app_id = " ")), app_id = "longbridge"),
            (; ac = paper, sub = "not JSON", app_id = "longbridge"))
            config = _v570_oauth(base, _v570_token(claims))
            ctx = SignalContext(config)
            with_logger(NullLogger()) do
                @test_throws failure signals(ctx)
                @test_throws failure signal(ctx, "fixture")
                @test_throws failure LongBridge.Client.http_get(config, "/v1/signals/fixture")
            end
        end
        @test isempty(seen)

        hk = SignalContext(_v570_oauth(base, _v570_token((; sub = hk_subject))))
        @test isempty(security_facts(hk, SecurityFactsOptions(symbol = "AAPL.US")))
        for claims in ((; sub = sg_subject, app_id = "longbridge"),
            (; ac = "lb_sg", sub = hk_subject), (; ac = "lbus", app_id = "longbridge"),
            (; ac = paper, app_id = ""), (; ac = paper, app_id = "longbridge_sg"))
            ctx = SignalContext(_v570_oauth(base, _v570_token(claims)))
            @test only(signals(ctx).signals).id == "fixture"
            @test signal(ctx, "fixture").id == "fixture"
        end
        token = "hk_m_" * _v570_token((; ac = paper))
        api_key = Settings("fixture", "secret", token, DateTime(2099); http_url = base)
        @test only(signals(SignalContext(api_key)).signals).id == "fixture"
    end
end
