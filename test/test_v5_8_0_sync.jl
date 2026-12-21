using Test, Base64, Dates, HTTP, JSON, Logging, LongBridge
using DecFP: Dec128
using LongBridge.Utils: construct

function _v580_token(claims)
    payload = rstrip(replace(base64encode(JSON.json(claims)), '+' => '-', '/' => '_'), '=')
    "fixture.$payload.signature"
end

function _v580_with_gateway(f)
    seen = NamedTuple[]
    respond = Ref{Any}(_ -> (0, (;)))
    server = HTTP.serve!("127.0.0.1", 0; listenany = true) do req
        uri = HTTP.URI(req.target)
        raw_path = first(split(req.target, '?'; limit = 2))
        record = (;
            method = String(req.method),
            target = String(req.target),
            raw_path = String(raw_path),
            path = String(uri.path),
            query = Dict(HTTP.URIs.queryparampairs(uri)),
            region = HTTP.header(req, "x-dc-region", ""),
        )
        push!(seen, record)
        code, data = respond[](record)
        body = JSON.json((; code, message = (code == 0 ? "" : "error"), data))
        HTTP.Response(200, ["Content-Type" => "application/json"]; body)
    end
    try
        f("http://127.0.0.1:$(HTTP.port(server))", seen, respond)
    finally
        close(server)
    end
end

@testset "v5.8.0 DepositDetail and WithdrawalDetail decoders" begin
    deposit = construct(DepositDetail, JSON.parse("""{
      "id":"2275166","order_id":"D1","bill_id":"0","created_at":1785916526,
      "updated_at":1785916600,"account_at":"1785917000","currency":"HKD",
      "amount":"1,000.00","receivable_amount":"1000","fee":"0","state":"已驳回",
      "state_code":5,"sub_state_code":0,"remark":"名字不符","client_to_see_remark":true,
      "bank_operation_type_id":"10","bank_operation_type_name":"FPS",
      "reference_no":"REF-1","channel_serial_no":"SER-1",
      "can_cancel":true,"can_reminder":1,"account_channel":"lb","account_no":"A1",
      "lb_bank_name":"HSBC","lb_bank_account":"123456789","lb_bank_code":"004",
      "lb_bank_addr":"Central","lb_bank_user_name":"LB","fps_account":"fps@lb",
      "to_bank_id":"7","to_bank_name":"HSBC","user_bank_name":"BOC",
      "user_bank_account":"987654","user_bank_swift_code":"BKCHHKHH",
      "user_card_id":"42","ant_user_bank_name":"Ant",
      "modify_fields":["name"],"need_modify_field_type":1,
      "modify_template":{"holder":"SECRET HOLDER"},
      "vochers":[{"key":"k","img_url":"https://x/receipt.png"},{"key":"k2","img_url":""}]
    }"""))
    @test deposit.id == "2275166"
    @test deposit.order_id == "D1" && deposit.bill_id == "0"
    @test deposit.state_code === DepositState.Rejected
    @test deposit.state_code_raw === Int32(5)
    @test deposit.remark == "名字不符"
    @test deposit.client_to_see_remark
    @test deposit.amount == parse(Dec128, "1000.00")
    @test deposit.receivable_amount == parse(Dec128, "1000")
    @test deposit.fee == parse(Dec128, "0")
    @test deposit.created_at == unix2datetime(1785916526)
    @test deposit.updated_at == unix2datetime(1785916600)
    @test deposit.account_at == unix2datetime(1785917000)
    @test deposit.voucher_count == 2
    @test deposit.modify_fields == ["name"]
    @test deposit.need_modify_field_type == 1
    @test deposit.can_cancel && deposit.can_reminder
    @test deposit.lb_bank_name == "HSBC" && deposit.user_card_id == "42"
    @test !hasproperty(deposit, :modify_template) && !hasproperty(deposit, :vochers)

    serialized = JSON.json(deposit)
    @test !occursin("receipt.png", serialized)
    @test !occursin("SECRET HOLDER", serialized)
    roundtrip = construct(DepositDetail, JSON.parse(serialized))
    @test roundtrip.voucher_count == 2
    @test roundtrip.state_code === DepositState.Rejected
    @test roundtrip.state_code_raw === Int32(5)
    @test roundtrip.remark == "名字不符"
    @test roundtrip.created_at == deposit.created_at
    @test roundtrip.account_at == deposit.account_at
    @test roundtrip.amount == deposit.amount

    # modify_fields is lenient (numbers -> text, null -> empty)
    lenient = construct(DepositDetail, JSON.parse("""{"id":"1","modify_fields":[1,"name",null]}"""))
    @test "1" in lenient.modify_fields && "name" in lenient.modify_fields
    @test isempty(construct(DepositDetail, JSON.parse("""{"id":"1","modify_fields":null}""")).modify_fields)

    # WithdrawalDetail decoding & personal data omission
    withdrawal = construct(WithdrawalDetail, JSON.parse("""{
      "id":"88","order_id":"W1","external_order_no":"EXT-1",
      "created_at":1785916526,"updated_at":"1785916600","currency":"HKD",
      "amount":"100","fee":"0","mmf_fee":"1.50","settlement":"T+0",
      "state":4,"state_description":"已汇出",
      "admin_remark":"已汇出","statement_remark":"note",
      "apply_type":"2","payment_method":"FPS","account_channel":"lb",
      "securities_account":"S1","card_id":"C1",
      "bank":"中银香港","bank_en":"BOCHK","account":"012345678901","swift_code":"BKCHHKHH",
      "can_edit_address":false,"can_edit_card":true,
      "name":"CHAN TAI MAN","bank_account_name":"CHAN TAI MAN",
      "payee_address":{"address":"1 Queen's Rd","payee_city":"Hong Kong","payee_country":"HK","payee_postcode":""},
      "items":[
        {"node":"apply","phase":"p1","title":"提交申请","desc":"d1","state":1,"time":"1785916526",
         "sub_items":[{"node":"n","title":"t","time":1785916526}]},
        {"node":"remit","title":"汇出","state":0,"estimate_time":1786000000,"estimate_desc":"预计 1 个工作日"}
      ],
      "records":[{"reversion":1}],"to_be_changed_card":{"account":"x"}
    }"""))
    @test withdrawal.id == "88" && withdrawal.order_id == "W1" && withdrawal.external_order_no == "EXT-1"
    @test withdrawal.state_code === WithdrawalState.Remitted
    @test withdrawal.state_code_raw === Int32(4)
    @test withdrawal.admin_remark == "已汇出" && withdrawal.statement_remark == "note"
    @test withdrawal.fee == parse(Dec128, "0") && withdrawal.mmf_fee == parse(Dec128, "1.50")
    @test withdrawal.apply_type == 2 && !withdrawal.can_edit_address && withdrawal.can_edit_card
    @test length(withdrawal.progress) == 2
    @test withdrawal.progress[1].time == unix2datetime(1785916526)
    @test length(withdrawal.progress[1].sub_steps) == 1
    @test withdrawal.progress[1].sub_steps[1].node == "n"
    @test withdrawal.progress[2].estimate_time == unix2datetime(1786000000)
    @test withdrawal.progress[2].estimate_desc == "预计 1 个工作日"

    w_json = JSON.json(withdrawal)
    for omitted in ("CHAN TAI MAN", "payee_address", "Queen's Rd", "records", "to_be_changed_card")
        @test !occursin(omitted, w_json)
    end
    w_back = construct(WithdrawalDetail, JSON.parse(w_json))
    @test w_back.state_code === WithdrawalState.Remitted
    @test w_back.state_code_raw === Int32(4)
    @test w_back.created_at == withdrawal.created_at
    @test length(w_back.progress) == 2
    @test w_back.progress[1].time == withdrawal.progress[1].time
    @test length(w_back.progress[1].sub_steps) == 1
    @test w_back.progress[1].sub_steps[1].time == withdrawal.progress[1].sub_steps[1].time
    @test w_back.progress[2].estimate_time == withdrawal.progress[2].estimate_time

    bare = construct(WithdrawalDetail, JSON.parse("""{"id":"1","payee_address":null,"items":null}"""))
    @test isempty(bare.progress)
end

@testset "v5.8.0 DepositDetail remark visibility rule" begin
    decode(s) = construct(DepositDetail, JSON.parse(s))

    @test decode("""{"id":"1","state_code":5,"remark":" 名字不符 ","client_to_see_remark":true}""").remark == "名字不符"

    for hidden in (
        """{"id":"1","state_code":5,"remark":"internal","client_to_see_remark":false}""",
        """{"id":"1","state_code":1,"remark":"old note","client_to_see_remark":true}""",
        """{"id":"1","state_code":5,"remark":"  ","client_to_see_remark":true}""",
    )
        decoded = decode(hidden)
        @test isnothing(decoded.remark)
        serialized = JSON.json(decoded)
        @test !occursin("internal", serialized)
        @test !occursin("old note", serialized)
    end

    unknown_state = decode("""{"id":"1","state_code":42,"remark":"r","client_to_see_remark":true}""")
    @test unknown_state.state_code === DepositState.Unknown
    @test unknown_state.state_code_raw === Int32(42)
    @test unknown_state.remark == "r"

    for missing_state in (
        """{"id":"1","remark":"补充资料","client_to_see_remark":true}""",
        """{"id":"1","state_code":null,"remark":"补充资料","client_to_see_remark":true}""",
    )
        decoded = decode(missing_state)
        @test decoded.state_code === DepositState.Processing
        @test decoded.state_code_raw === Int32(0)
        @test decoded.remark == "补充资料"
    end
end

@testset "v5.8.0 AssetContext detail routes and errors" begin
    @test INVALID_ARGUMENT_CODE == -400001
    @test RECORD_NOT_FOUND_CODE == -404001

    for unset in ("", " ", "0")
        @test LongBridge.Asset._is_unset_id(unset)
    end
    for set in ("1", "2275166", "00")
        @test !LongBridge.Asset._is_unset_id(set)
    end

    token = _v580_token((; ac = "lb_sg"))
    _v580_with_gateway() do base, seen, respond
        cfg = Settings("app_key", "app_secret", token, DateTime(2099); http_url = base)
        ctx = AssetContext(cfg)

        respond[] = req -> begin
            if req.raw_path == "/v1/account/deposits/2275166"
                (0, (; id = "2275166", state_code = 5, remark = "r", client_to_see_remark = true))
            elseif req.raw_path == "/v1/account/withdrawals/88"
                (0, (; id = "88", state = 4, admin_remark = "a"))
            elseif req.raw_path == "/v1/account/deposits/%2E%2E%2Fwithdrawals"
                (0, (;))
            elseif req.raw_path == "/v1/account/withdrawals/zero-id"
                (0, (; id = "0"))
            else
                (203501, nothing)
            end
        end

        d = deposit_detail(ctx, " 2275166 ")
        @test d.id == "2275166" && d.remark == "r"
        @test seen[end].raw_path == "/v1/account/deposits/2275166"
        @test seen[end].query["account_channel"] == "lb_sg"

        w = withdrawal_detail(ctx, "88")
        @test w.id == "88" && w.admin_remark == "a"
        @test seen[end].raw_path == "/v1/account/withdrawals/88"

        # Path segment percent-encoding & empty record -> RECORD_NOT_FOUND_CODE
        err = try
            deposit_detail(ctx, "../withdrawals")
            nothing
        catch e
            e
        end
        @test err isa LongBridgeError && err.code == RECORD_NOT_FOUND_CODE
        @test seen[end].raw_path == "/v1/account/deposits/%2E%2E%2Fwithdrawals"

        err_zero = try
            withdrawal_detail(ctx, "zero-id")
            nothing
        catch e
            e
        end
        @test err_zero isa LongBridgeError && err_zero.code == RECORD_NOT_FOUND_CODE

        # Empty/blank ID refused before any request
        count_before = length(seen)
        for blank in ("", "   ")
            for fn in (deposit_detail, withdrawal_detail)
                e = try
                    fn(ctx, blank)
                    nothing
                catch ex
                    ex
                end
                @test e isa LongBridgeError && e.code == INVALID_ARGUMENT_CODE
            end
        end
        @test length(seen) == count_before

        # US credentials rejected locally
        us_cfg = Settings("us_key", "app_secret", "us_token", DateTime(2099); http_url = base)
        us_ctx = AssetContext(us_cfg)
        with_logger(NullLogger()) do
            for fn in (deposit_detail, withdrawal_detail)
                e = try
                    fn(us_ctx, "1")
                    nothing
                catch ex
                    ex
                end
                @test e isa LongBridgeError && e.code == 403
            end
        end
        @test length(seen) == count_before
    end
end
