using Test, LongBridge, ProtoBuf

@testset "Quote requests preserve repeated symbols" begin
    protocol = LongBridge.QuoteProtocol
    symbols = ["700.HK", "AAPL.US"]
    sub_types = [SubType.QUOTE, SubType.DEPTH]

    function roundtrip(request)
        buffer = IOBuffer()
        ProtoBuf.encode(ProtoBuf.ProtoEncoder(buffer), request)
        seekstart(buffer)
        return ProtoBuf.decode(ProtoBuf.ProtoDecoder(buffer), typeof(request))
    end

    @test roundtrip(protocol.MultiSecurityRequest(symbols)).symbol == symbols
    @testset "Subscribe, first push = $first_push" for first_push in (false, true)
        decoded = roundtrip(protocol.QuoteSubscribeRequest(symbols, sub_types, first_push))
        @test decoded.symbol == symbols
        @test decoded.sub_type == sub_types
        @test decoded.is_first_push == first_push
    end
    @testset "Unsubscribe, all = $unsub_all" for unsub_all in (false, true)
        targets = unsub_all ? String[] : symbols
        decoded = roundtrip(protocol.QuoteUnsubscribeRequest(targets, sub_types, unsub_all))
        @test decoded.symbol == targets
        @test decoded.sub_type == sub_types
        @test decoded.unsub_all == unsub_all
    end
end
