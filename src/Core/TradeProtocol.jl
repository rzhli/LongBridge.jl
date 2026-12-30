# 基于官方 trade.proto 的Julia实现
# 专门用于交易WebSocket协议的Protocol Buffer消息

module TradeProtocol

import ProtoBuf as PB
using ProtoBuf: OneOf
using EnumX
using Dates
using JSON
using JSON.StructUtils: @nonstruct, @kwarg
using Printf
using ..QuoteProtocol: SecurityBoard
using ..Constant
using ..Utils
import ..Utils: construct

export Command,
    DispatchType,
    ContentType,
    Sub,
    SubResponse,
    SubResponseFail,
    Unsub,
    UnsubResponse,
    Notification,
    OrderType,
    OrderStatus,
    TopicType,
    Execution,
    OrderSide,
    OrderTag,
    AttachedOrderType,
    AttachedOrderDetail,
    SubmitAttachedParams,
    ReplaceAttachedParams,
    MultiLegStrategy,
    MultiLegPosition,
    ContractDirection,
    MultiLegOrderLeg,
    MultiLegInfo,
    SubmitMultiLegOrderLeg,
    SubmitMultiLegOrderOptions,
    multileg_strategy_str,
    TimeInForceType,
    TriggerStatus,
    OutsideRTH,
    Order,
    PushOrderChanged,
    MarginRatio,
    RiskAssessment,
    CommissionFreeStatus,
    DeductionStatus,
    ChargeCategoryCode,
    OrderHistoryDetail,
    OrderChargeFee,
    OrderChargeItem,
    OrderChargeDetail,
    OrderDetail,
    BalanceType,
    EstimateMaxPurchaseQuantityResponse,
    AllExecutionsResponse,
    FrozenTransactionFee,
    CashInfo,
    AccountBalance,
    CashFlow,
    CashFlowDirection,
    FundPositionsResponse,
    FundPositionChannel,
    FundPosition,
    StockPositionsResponse,
    StockPositionChannel,
    StockPosition,
    SubmitOrderResponse,
    ExecutionResponse,
    TodayExecutionResponse,
    RiskLevel,
    SubmitOrderOptions,
    ReplaceOrderOptions,
    GetHistoryExecutionsOptions,
    GetTodayExecutionsOptions,
    GetAllExecutionsOptions,
    GetHistoryOrdersOptions,
    GetUSHistoryOrders,
    QueryUSOrdersOptions,
    GetTodayOrdersOptions,
    GetCashFlowOptions,
    GetFundPositionsOptions,
    GetStockPositionsOptions,
    EstimateMaxPurchaseQuantityOptions,
    PushEvent

# --- Order Type Enum ---
@enumx OrderType begin
    UNKNOWN = 0
    LO = 1      # 限价单 (HK, US)
    ELO = 2     # 增强限价单 (HK)
    MO = 3      # 市价单 (HK, US)
    AO = 4      # 竞价市价单 (HK)
    ALO = 5     # 竞价限价单 (HK)
    ODD = 6     # 碎股单挂单 (HK)
    LIT = 7     # 触价限价单 (HK, US)
    MIT = 8     # 触价市价单 (HK, US)
    TSLPAMT = 9 # 跟踪止损限价单 (跟踪金额) (HK, US)
    TSLPPCT = 10 # 跟踪止损限价单 (跟踪涨跌幅) (HK, US)
    SLO = 11    # 特殊限价单 (HK)
end

# --- Order Status Enum ---
@enumx OrderStatus begin
    Unknown = 0             # 未知
    NotReported = 1         # 待提交
    ReplacedNotReported = 2 # 待提交 (改单成功)
    ProtectedNotReported = 3 # 待提交 (保价订单)
    VarietiesNotReported = 4 # 待提交 (条件单)
    FilledStatus = 5              # 已成交
    WaitToNew = 6           # 已提待报
    NewStatus = 7                 # 已委托
    WaitToReplace = 8       # 修改待报
    PendingReplaceStatus = 9      # 待修改
    ReplacedStatus = 10           # 已修改
    PartialFilledStatus = 11      # 部分成交
    WaitToCancel = 12       # 撤销待报
    PendingCancelStatus = 13      # 待撤回
    RejectedStatus = 14           # 已拒绝
    CanceledStatus = 15           # 已撤单
    ExpiredStatus = 16            # 已过期
    PartialWithdrawal = 17  # 部分撤单
    DelayedNotReported = 18 # 时间条件单监控中（追加，保留旧枚举值）
end

# 交易网关命令定义
@enumx Command begin
    CMD_UNKNOWN = 0
    CMD_SUB = 16
    CMD_UNSUB = 17
    CMD_NOTIFY = 18
end

# 分发类型
@enumx DispatchType begin
    DISPATCH_UNDEFINED = 0
    DISPATCH_DIRECT = 1
    DISPATCH_BROADCAST = 2
end

# 内容类型
@enumx ContentType begin
    CONTENT_UNDEFINED = 0
    CONTENT_JSON = 1
    CONTENT_PROTO = 2
end

# SubResponse 失败信息
struct SubResponseFail
    topic::String
    reason::String
end
PB.default_values(::Type{SubResponseFail}) = (; topic = "", reason = "")
PB.field_numbers(::Type{SubResponseFail}) = (; topic = 1, reason = 2)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:SubResponseFail})
    topic = ""
    reason = ""
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 1
            topic = PB.decode(d, String)
        elseif field_number == 2
            reason = PB.decode(d, String)
        else
            PB.skip(d, wire_type)
        end
    end
    return SubResponseFail(topic, reason)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::SubResponseFail)
    initpos = position(e.io)
    !isempty(x.topic) && PB.encode(e, 1, x.topic)
    !isempty(x.reason) && PB.encode(e, 2, x.reason)
    return position(e.io) - initpos
end
function PB._encoded_size(x::SubResponseFail)
    encoded_size = 0
    !isempty(x.topic) && (encoded_size += PB._encoded_size(x.topic, 1))
    !isempty(x.reason) && (encoded_size += PB._encoded_size(x.reason, 2))
    return encoded_size
end

# 订阅请求 - 命令16
struct Sub
    topics::Vector{String}
end
PB.default_values(::Type{Sub}) = (; topics = String[])
PB.field_numbers(::Type{Sub}) = (; topics = 1)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:Sub})
    topics = String[]
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 1
            PB.decode!(d, PB.BufferedVector(topics))
        else
            PB.skip(d, wire_type)
        end
    end
    return Sub(topics)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::Sub)
    initpos = position(e.io)
    !isempty(x.topics) && PB.encode(e, 1, x.topics)
    return position(e.io) - initpos
end
function PB._encoded_size(x::Sub)
    encoded_size = 0
    !isempty(x.topics) && (encoded_size += PB._encoded_size(x.topics, 1))
    return encoded_size
end

# 订阅响应
struct SubResponse
    success::Vector{String}     # 订阅成功
    fail::Vector{SubResponseFail}  # 订阅失败
    current::Vector{String}     # 当前订阅
end
PB.default_values(::Type{SubResponse}) =
    (; success = String[], fail = SubResponseFail[], current = String[])
PB.field_numbers(::Type{SubResponse}) = (; success = 1, fail = 2, current = 3)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:SubResponse})
    success = String[]
    fail = SubResponseFail[]
    current = String[]
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 1
            PB.decode!(d, PB.BufferedVector(success))
        elseif field_number == 2
            PB.decode!(d, PB.BufferedVector(fail))
        elseif field_number == 3
            PB.decode!(d, PB.BufferedVector(current))
        else
            PB.skip(d, wire_type)
        end
    end
    return SubResponse(success, fail, current)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::SubResponse)
    initpos = position(e.io)
    !isempty(x.success) && PB.encode(e, 1, x.success)
    !isempty(x.fail) && PB.encode(e, 2, x.fail)
    !isempty(x.current) && PB.encode(e, 3, x.current)
    return position(e.io) - initpos
end
function PB._encoded_size(x::SubResponse)
    encoded_size = 0
    !isempty(x.success) && (encoded_size += PB._encoded_size(x.success, 1))
    !isempty(x.fail) && (encoded_size += PB._encoded_size(x.fail, 2))
    !isempty(x.current) && (encoded_size += PB._encoded_size(x.current, 3))
    return encoded_size
end

# 取消订阅请求 - 命令17
struct Unsub
    topics::Vector{String}
end
PB.default_values(::Type{Unsub}) = (; topics = String[])
PB.field_numbers(::Type{Unsub}) = (; topics = 1)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:Unsub})
    topics = String[]
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 1
            PB.decode!(d, PB.BufferedVector(topics))
        else
            PB.skip(d, wire_type)
        end
    end
    return Unsub(topics)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::Unsub)
    initpos = position(e.io)
    !isempty(x.topics) && PB.encode(e, 1, x.topics)
    return position(e.io) - initpos
end
function PB._encoded_size(x::Unsub)
    encoded_size = 0
    !isempty(x.topics) && (encoded_size += PB._encoded_size(x.topics, 1))
    return encoded_size
end

# 取消订阅响应
struct UnsubResponse
    current::Vector{String}     # 当前订阅
end
PB.default_values(::Type{UnsubResponse}) = (; current = String[])
PB.field_numbers(::Type{UnsubResponse}) = (; current = 3)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:UnsubResponse})
    current = String[]
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 3
            PB.decode!(d, PB.BufferedVector(current))
        else
            PB.skip(d, wire_type)
        end
    end
    return UnsubResponse(current)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::UnsubResponse)
    initpos = position(e.io)
    !isempty(x.current) && PB.encode(e, 3, x.current)
    return position(e.io) - initpos
end
function PB._encoded_size(x::UnsubResponse)
    encoded_size = 0
    !isempty(x.current) && (encoded_size += PB._encoded_size(x.current, 3))
    return encoded_size
end

# 推送通知 - 命令18
struct Notification
    topic::String
    content_type::ContentType.T
    dispatch_type::DispatchType.T
    data::Vector{UInt8}
end
PB.default_values(::Type{Notification}) = (;
    topic = "",
    content_type = ContentType.CONTENT_UNDEFINED,
    dispatch_type = DispatchType.DISPATCH_UNDEFINED,
    data = UInt8[],
)
PB.field_numbers(::Type{Notification}) =
    (; topic = 1, content_type = 2, dispatch_type = 3, data = 4)

function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:Notification})
    topic = ""
    content_type = ContentType.CONTENT_UNDEFINED
    dispatch_type = DispatchType.DISPATCH_UNDEFINED
    data = UInt8[]
    while !PB.message_done(d)
        field_number, wire_type = PB.decode_tag(d)
        if field_number == 1
            topic = PB.decode(d, String)
        elseif field_number == 2
            content_type = PB.decode(d, ContentType.T)
        elseif field_number == 3
            dispatch_type = PB.decode(d, DispatchType.T)
        elseif field_number == 4
            data = PB.decode(d, Vector{UInt8})
        else
            PB.skip(d, wire_type)
        end
    end
    return Notification(topic, content_type, dispatch_type, data)
end

function PB.encode(e::PB.AbstractProtoEncoder, x::Notification)
    initpos = position(e.io)
    !isempty(x.topic) && PB.encode(e, 1, x.topic)
    x.content_type != ContentType.CONTENT_UNDEFINED && PB.encode(e, 2, x.content_type)
    x.dispatch_type != DispatchType.DISPATCH_UNDEFINED && PB.encode(e, 3, x.dispatch_type)
    !isempty(x.data) && PB.encode(e, 4, x.data)
    return position(e.io) - initpos
end
function PB._encoded_size(x::Notification)
    encoded_size = 0
    !isempty(x.topic) && (encoded_size += PB._encoded_size(x.topic, 1))
    x.content_type != ContentType.CONTENT_UNDEFINED &&
        (encoded_size += PB._encoded_size(x.content_type, 2))
    x.dispatch_type != DispatchType.DISPATCH_UNDEFINED &&
        (encoded_size += PB._encoded_size(x.dispatch_type, 3))
    !isempty(x.data) && (encoded_size += PB._encoded_size(x.data, 4))
    return encoded_size
end

"""
Topic type
"""
@enumx TopicType begin
    Private = 0
end

"""
Order side
"""
@enumx OrderSide begin
    UnknownSide = 0
    Buy = 1
    Sell = 2
end

"""
Order tag
"""
@enumx OrderTag begin
    UnknownTag = 0
    Normal = 1
    LongTerm = 2
    Grey = 3
end

# ── 多腿期权组合订单（#575 + #590）────────────────────────────────
# 多腿策略类型。服务端按字符串名读写（如 "VerticalCallSpread"），
# 反序列化也接受数字别名 "0".."8"。
@enumx MultiLegStrategy begin
    Unknown = -1
    CoveredCall = 0
    CoveredPut = 1
    VerticalCallSpread = 2
    VerticalPutSpread = 3
    Collar = 4
    Straddle = 5
    Strangle = 6
    CalendarCallSpread = 7
    CalendarPutSpread = 8
end
const _MULTILEG_STRATEGY_NAMES = Dict(
    MultiLegStrategy.CoveredCall => "CoveredCall",
    MultiLegStrategy.CoveredPut => "CoveredPut",
    MultiLegStrategy.VerticalCallSpread => "VerticalCallSpread",
    MultiLegStrategy.VerticalPutSpread => "VerticalPutSpread",
    MultiLegStrategy.Collar => "Collar",
    MultiLegStrategy.Straddle => "Straddle",
    MultiLegStrategy.Strangle => "Strangle",
    MultiLegStrategy.CalendarCallSpread => "CalendarCallSpread",
    MultiLegStrategy.CalendarPutSpread => "CalendarPutSpread",
)
multileg_strategy_str(s::MultiLegStrategy.T) = get(_MULTILEG_STRATEGY_NAMES, s, "")
function JSON.lift(::Type{MultiLegStrategy.T}, value::AbstractString)
    for (k, v) in _MULTILEG_STRATEGY_NAMES
        value == v && return k
    end
    # 数字别名
    n = tryparse(Int, value)
    isnothing(n) || (0 <= n <= 8 && return MultiLegStrategy.T(n))
    return MultiLegStrategy.Unknown
end
JSON.lift(::Type{MultiLegStrategy.T}, value::Symbol) =
    JSON.lift(MultiLegStrategy.T, String(value))
JSON.lift(::Type{MultiLegStrategy.T}, value::Integer) =
    (0 <= value <= 8) ? MultiLegStrategy.T(Int(value)) : MultiLegStrategy.Unknown

# 持仓方向
@enumx MultiLegPosition begin
    Unknown = 0
    Long = 1
    Short = 2
end
function JSON.lift(::Type{MultiLegPosition.T}, value::AbstractString)
    value == "LONG" && return MultiLegPosition.Long
    value == "SHORT" && return MultiLegPosition.Short
    return MultiLegPosition.Unknown
end
JSON.lift(::Type{MultiLegPosition.T}, value::Symbol) =
    JSON.lift(MultiLegPosition.T, String(value))

# 合约类型（call/put）
@enumx ContractDirection begin
    Unknown = 0
    Call = 1
    Put = 2
end
function JSON.lift(::Type{ContractDirection.T}, value::AbstractString)
    value == "C" && return ContractDirection.Call
    value == "P" && return ContractDirection.Put
    return ContractDirection.Unknown
end
JSON.lift(::Type{ContractDirection.T}, value::Symbol) =
    JSON.lift(ContractDirection.T, String(value))

# LongBridge sends `"Gtc"`/`"GTC"` where the enum member is `LongTerm`, so the
# default name-matching `lift` for enums is not enough: JSON.jl calls `JSON.lift`
# whenever a JSON value has to become an `OrderTag.T`.
function JSON.lift(::Type{OrderTag.T}, value::AbstractString)
    value == "Gtc" && return OrderTag.LongTerm
    value == "GTC" && return OrderTag.LongTerm
    value == "Normal" && return OrderTag.Normal
    value == "Grey" && return OrderTag.Grey
    return OrderTag.UnknownTag
end
JSON.lift(::Type{OrderTag.T}, value::Symbol) = JSON.lift(OrderTag.T, String(value))

"""
Time in force type
"""
@enumx TimeInForceType begin
    UnknownTIF = 0
    Day = 1
    GTC = 2     # Good Till Cancelled
    GTD = 7     # Good Till Date
end

"""
Trigger price type
"""
@enumx TriggerPriceType begin
    Unknown = 0
    LIT = 1
    MIT = 2
end

"""
Trigger status
"""
@enumx TriggerStatus begin
    NOT_USED = 0
    Deactive = 1
    Active = 2
    Released = 3
end

"""
Enable or disable outside regular trading hours
"""
@enumx OutsideRTH begin
    UnknownOutsideRth = 0
    RTH_ONLY = 1
    ANY_TIME = 2
    OVERNIGHT = 3
    "Option pre-market"
    OptionPreMarket = 4
    "Option pre-market and overnight"
    PreMarketAndOvernight = 5
end

JSON.lower(value::OutsideRTH.T) =
    value === OutsideRTH.OptionPreMarket ? "OPTION_PRE_MARKET" :
    value === OutsideRTH.PreMarketAndOvernight ? "PRE_MARKET_AND_OVERNIGHT" : string(value)
JSON.lower(::JSON.JSONStyle, value::OutsideRTH.T) = JSON.lower(value)

function JSON.lift(::Type{OutsideRTH.T}, value::AbstractString)
    value == "RTH_ONLY" && return OutsideRTH.RTH_ONLY
    value == "ANY_TIME" && return OutsideRTH.ANY_TIME
    value == "OVERNIGHT" && return OutsideRTH.OVERNIGHT
    value == "OPTION_PRE_MARKET" && return OutsideRTH.OptionPreMarket
    value == "PRE_MARKET_AND_OVERNIGHT" && return OutsideRTH.PreMarketAndOvernight
    return OutsideRTH.UnknownOutsideRth
end
JSON.lift(::Type{OutsideRTH.T}, value::Symbol) = JSON.lift(OutsideRTH.T, String(value))

"""Attached take-profit / stop-loss order type (wire values are strings)."""
@enumx AttachedOrderType begin
    Unknown = 0
    ProfitTaker = 1
    StopLoss = 2
    Bracket = 3
end

function JSON.lift(::Type{AttachedOrderType.T}, value::AbstractString)
    value == "PROFIT_TAKER" && return AttachedOrderType.ProfitTaker
    value == "STOP_LOSS" && return AttachedOrderType.StopLoss
    value == "BRACKET" && return AttachedOrderType.Bracket
    return AttachedOrderType.Unknown
end
_attached_order_type_str(value::AttachedOrderType.T) =
    value === AttachedOrderType.ProfitTaker ? "PROFIT_TAKER" :
    value === AttachedOrderType.StopLoss ? "STOP_LOSS" :
    value === AttachedOrderType.Bracket ? "BRACKET" : "Unknown"

# Match upstream's lenient optional i32 decoder, not Julia's float/bool coercions.
function _attached_depth_level(value)
    value isa Bool && return nothing
    n = value isa Integer ? value :
        value isa AbstractString ? tryparse(Int64, strip(value)) : nothing
    (isnothing(n) || n == 0 || !(typemin(Int32) <= n <= typemax(Int32))) && return nothing
    return Int32(n)
end

"""
Attached order returned by order queries. Prices/quantities use `Dec64`;
`updated_at` and `submitted_at` use UTC+8, like other trade readback timestamps.
`limit_depth_level` is unset for missing, null, zero or invalid int32 values.
"""
@nonstruct struct AttachedOrderDetail
    order_id::String
    attached_type_display::AttachedOrderType.T
    trigger_price::Union{Dec64,Nothing}
    quantity::Dec64
    executed_qty::Dec64
    status::OrderStatus.T
    updated_at::DateTime
    withdrawn::Bool
    gtd::Union{Date,Nothing}
    time_in_force::TimeInForceType.T
    counter_id::String
    trigger_status::Union{TriggerStatus.T,Nothing}
    executed_amount::Dec64
    tag::OrderTag.T
    submitted_at::DateTime
    executed_price::Union{Dec64,Nothing}
    force_only_rth::Union{OutsideRTH.T,Nothing}
    reviewed::Bool
    activate_order_type::OrderType.T
    activate_rth::Union{OutsideRTH.T,Nothing}
    submit_price::Union{Dec64,Nothing}
    limit_depth_level::Union{Int32,Nothing}
end

_attached_optional_rth(v) =
    isnothing(v) || v == "UnknownOutsideRth" ? nothing : JSON.lift(OutsideRTH.T, v)

function JSON.lift(::Type{AttachedOrderDetail}, obj::AbstractDict)
    gtd = get(obj, "gtd", nothing)
    trigger = get(obj, "trigger_status", nothing)
    trigger_status = isnothing(trigger) || trigger == "NOT_USED" ? nothing :
        trigger == "DEACTIVE" ? TriggerStatus.Deactive :
        trigger == "ACTIVE" ? TriggerStatus.Active :
        trigger == "RELEASED" ? TriggerStatus.Released : TriggerStatus.NOT_USED
    AttachedOrderDetail(
        String(obj["order_id"]),
        JSON.lift(AttachedOrderType.T, obj["attached_type_display"]),
        Utils._parse_optional_decimal(get(obj, "trigger_price", nothing)),
        safeparse(Dec64, obj["quantity"]),
        safeparse(Dec64, obj["executed_qty"]),
        JSON.lift(OrderStatus.T, obj["status"]),
        to_china_time(obj["updated_at"]),
        obj["withdrawn"],
        isnothing(gtd) || isempty(gtd) ? nothing : Date(gtd),
        JSON.lift(TimeInForceType.T, obj["time_in_force"]),
        String(obj["counter_id"]),
        trigger_status,
        safeparse(Dec64, obj["executed_amount"]),
        JSON.lift(OrderTag.T, obj["tag"]),
        to_china_time(obj["submitted_at"]),
        Utils._parse_optional_decimal(get(obj, "executed_price", nothing)),
        _attached_optional_rth(get(obj, "force_only_rth", nothing)),
        obj["reviewed"],
        JSON.lift(OrderType.T, obj["activate_order_type"]),
        _attached_optional_rth(get(obj, "activate_rth", nothing)),
        Utils._parse_optional_decimal(get(obj, "submit_price", nothing)),
        _attached_depth_level(get(obj, "limit_depth_level", nothing)),
    )
end
construct(::Type{AttachedOrderDetail}, obj::JSONObject) = JSON.lift(AttachedOrderDetail, obj)

JSON.lower(detail::AttachedOrderDetail) = NamedTuple{fieldnames(AttachedOrderDetail)}(Tuple(
    getfield(detail, field) for field in fieldnames(AttachedOrderDetail)
))

"""
Commission free status
"""
@enumx CommissionFreeStatus begin
    Unknown = 0
    None = 1
    Calculated = 2
    Pending = 3
    Ready = 4
end

"""
Deduction status
"""
@enumx DeductionStatus begin
    UNKNOWN = 0
    NONE = 1
    NO_DATA = 2
    PENDING = 3
    DONE = 4
end

"""
Charge category code
"""
@enumx ChargeCategoryCode begin
    UNKNOWN = 0
    BROKER_FEES = 1
    THIRD_FEES = 2
end

"""
Balance type
"""
@enumx BalanceType begin
    UnknownBalance = 0
    Cash = 1
    Stock = 2
    Fund = 3
end

"""
Cash flow direction
"""
@enumx CashFlowDirection begin
    UnknownDirection = 0
    Out = 1
    In = 2
end

"""
Risk level
"""
@enumx RiskLevel begin
    Safe = 0
    Moderate = 1
    Warning = 2
    Danger = 3
end

# Data Structures

"""
Execution information. Quantity and price use `Dec64`, including fractional
crypto fills. Missing/null `side` becomes `UnknownSide`. Unix-second timestamps
use UTC+8, like other trade readbacks; existing ISO DateTime input is preserved.
"""
@nonstruct struct Execution
    order_id::String
    trade_id::String
    symbol::String
    trade_done_at::DateTime
    quantity::Dec64
    price::Dec64
    side::OrderSide.T
end

function JSON.lift(::Type{Execution}, obj::AbstractDict)
    time = obj["trade_done_at"]
    timestamp = time isa AbstractString ? tryparse(Int64, time) : time
    done_at = timestamp isa Integer && !(timestamp isa Bool) ? to_china_time(timestamp) :
        JSON.lift(DateTime, time)
    side = get(obj, "side", nothing)
    Execution(String(obj["order_id"]), String(obj["trade_id"]), String(obj["symbol"]),
              done_at, safeparse(Dec64, obj["quantity"]), safeparse(Dec64, obj["price"]),
              isnothing(side) ? OrderSide.UnknownSide : JSON.lift(OrderSide.T, side))
end

construct(::Type{Execution}, obj::JSONObject) = JSON.lift(Execution, obj)
JSON.lower(value::Execution) = NamedTuple{fieldnames(Execution)}(Tuple(
    getfield(value, field) for field in fieldnames(Execution)
))

# --- 多腿组合订单：回读结构（today_orders/history_orders/order_detail/push）---

"""组合订单中的一条腿（服务端回读）。"""
struct MultiLegOrderLeg
    symbol::String                       # 期权合约代码，ticker.region
    side::OrderSide.T                    # 订单方向
    position::MultiLegPosition.T         # 持仓方向
    ratio_quantity::Float64              # 腿的比例数量
    strike_price::Union{Float64,Nothing} # 行权价
    expire_date::Union{Date,Nothing}     # 到期日
    contract_direction::ContractDirection.T  # 合约类型
end
function construct(::Type{MultiLegOrderLeg}, obj::JSONObject)
    sp = get(obj, :strike_price, nothing)
    ed = get(obj, :expire_date, nothing)
    rq = get(obj, :ratio_quantity, "")
    MultiLegOrderLeg(
        String(get(obj, :symbol, "")),
        JSON.lift(OrderSide.T, get(obj, :side, "")),
        JSON.lift(MultiLegPosition.T, String(get(obj, :position, ""))),
        (isnothing(rq) || rq == "") ? 0.0 : parse(Float64, string(rq)),
        (isnothing(sp) || sp == "") ? nothing : parse(Float64, string(sp)),
        (isnothing(ed) || ed == "") ? nothing : Date(string(ed), dateformat"yyyymmdd"),
        JSON.lift(ContractDirection.T, String(get(obj, :contract_direction, ""))),
    )
end

"""组合订单的多腿策略信息（服务端回读）。"""
struct MultiLegInfo
    strategy::MultiLegStrategy.T
    strategy_name::String
    multileg_id::String
    code::String
    legs::Vector{MultiLegOrderLeg}
end
function construct(::Type{MultiLegInfo}, obj::JSONObject)
    legs_raw = get(obj, :legs, nothing)
    legs =
        isnothing(legs_raw) ? MultiLegOrderLeg[] :
        MultiLegOrderLeg[construct(MultiLegOrderLeg, x) for x in legs_raw]
    MultiLegInfo(
        JSON.lift(MultiLegStrategy.T, String(get(obj, :strategy, ""))),
        String(get(obj, :strategy_name, "")),
        String(get(obj, :multileg_id, "")),
        String(get(obj, :code, "")),
        legs,
    )
end

"""
Order information
"""
@kwarg struct Order
    order_id::String
    status::OrderStatus.T
    stock_name::String
    quantity::Int64
    executed_quantity::Int64
    price::Union{Float64,Nothing}
    executed_price::Union{Float64,Nothing}
    submitted_at::DateTime
    side::OrderSide.T
    symbol::String
    order_type::OrderType.T
    last_done::Union{Float64,Nothing}
    trigger_price::Union{Float64,Nothing}
    msg::String
    tag::OrderTag.T
    time_in_force::TimeInForceType.T
    expire_date::Union{Date,Nothing}
    updated_at::Union{DateTime,Nothing}
    trigger_at::Union{DateTime,Nothing}
    trailing_amount::Union{Float64,Nothing}
    trailing_percent::Union{Float64,Nothing}
    limit_offset::Union{Float64,Nothing}
    trigger_status::TriggerStatus.T
    currency::String
    outside_rth::OutsideRTH.T
    remark::String
    multi_leg::Union{MultiLegInfo,Nothing}
    delayed_until::Union{DateTime,Nothing} # UTC+8, like submitted_at
    attached_orders::Vector{AttachedOrderDetail} = AttachedOrderDetail[]
end


"""
Push order changed information
"""
struct PushOrderChanged
    side::OrderSide.T
    stock_name::String
    submitted_quantity::Union{Int64,Nothing}
    symbol::String
    order_type::OrderType.T
    submitted_price::Union{Float64,Nothing}
    executed_quantity::Union{Int64,Nothing}
    executed_price::Union{Float64,Nothing}
    order_id::String
    currency::String
    status::OrderStatus.T
    submitted_at::Union{DateTime,Nothing}
    updated_at::Union{DateTime,Nothing}
    trigger_price::Union{Float64,Nothing}
    msg::String
    tag::OrderTag.T
    trigger_status::Union{TriggerStatus.T,Nothing}
    trigger_at::Union{DateTime,Nothing}
    trailing_amount::Union{Float64,Nothing}
    trailing_percent::Union{Float64,Nothing}
    limit_offset::Union{Float64,Nothing}
    account_no::String
    last_share::Union{Int64,Nothing}
    last_price::Union{Float64,Nothing}
    remark::String
end

"""
Margin ratio information
"""
struct MarginRatio
    im_factor::Float64
    mm_factor::Float64
    fm_factor::Float64
end

function construct(::Type{MarginRatio}, obj::JSONObject)
    MarginRatio(
        safeparse(Float64, obj.im_factor),
        safeparse(Float64, obj.mm_factor),
        safeparse(Float64, obj.fm_factor),
    )
end

function Base.show(io::IO, r::MarginRatio)
    print(
        io,
        "MarginRatio(im_factor: $(r.im_factor), mm_factor: $(r.mm_factor), fm_factor: $(r.fm_factor))",
    )
end

# --- Lenient decoders for RiskAssessment (upstream serde_utils `*_lenient`) ---

# A JSON integer or an integer string (the gateway sends int64 as strings).
# Anything else (null, booleans, floats, non-numeric strings, values outside
# Int64) becomes 0, so a change in how a number is encoded cannot fail the call.
# Strings follow upstream's grammar exactly: surrounding whitespace, one
# optional sign, decimal digits. Julia's own parser would also take `0x10` or
# `- 5`.
function _lenient_int(value)::Int64
    value isa Bool && return 0
    n = if value isa Integer
        value
    elseif value isa AbstractString
        text = strip(value)
        occursin(r"^[+-]?[0-9]+\z", text) ? tryparse(Int64, text; base = 10) : nothing
    else
        nothing
    end
    (isnothing(n) || !(typemin(Int64) <= n <= typemax(Int64))) && return 0
    return Int64(n)
end

function _lenient_int32(value)::Int32
    n = _lenient_int(value)
    return typemin(Int32) <= n <= typemax(Int32) ? Int32(n) : Int32(0)
end

# Strings as-is, null as an empty string, anything else as compact JSON text.
_lenient_string(value)::String =
    value isa AbstractString ? String(value) : isnothing(value) ? "" : JSON.json(value)

# Anything other than a JSON array (null, an object, a scalar) becomes empty.
_lenient_string_vec(value) =
    value isa AbstractVector ? String[_lenient_string(item) for item in value] : String[]

# Anything other than a JSON object (null, an array such as `[]`, a scalar)
# becomes an empty map.
function _lenient_map(decode, ::Type{V}, value) where {V}
    out = Dict{String,V}()
    value isa AbstractDict || return out
    for (key, item) in value
        out[String(key)] = decode(item)
    end
    return out
end

"""
Risk assessment (suitability questionnaire) result of the current member, from
`GET /v1/members/me/risk-assessment` (see `risk_assessment`). It mirrors the
server response field for field; nothing is interpreted or unit-converted:

- `risk`: risk level of the latest questionnaire (e.g. `"A5"`). The scale is
  not documented, so do not infer an ordering between levels. May be empty.
- `pi`: professional-investor (PI) status code. The code values are not
  documented; treat it as opaque.
- `approvals`: approval states keyed by item (e.g. `car`, `cka`, `risk_audit`,
  `is_corporate_client`). Values are the server's strings, not booleans:
  `is_corporate_client` arrives as `"true"` / `"false"`.
- `re_authentication`: re-authentication flag (empty when not set).
- `pi_end_at`: PI status end time as a raw integer (`0` when not set). Its unit
  (seconds or milliseconds) is not documented, so it is not converted.
- `deadlines`: deadlines keyed by item; raw integers with the same unit caveat.
- `risk_assessment_at`: date of the latest assessment as the server's string
  (e.g. `"2026-10-14"`); the `yyyy-mm-dd` form is not guaranteed. Null and
  absent also decode to `""`, so empty does not by itself mean "never assessed".
- `score`: questionnaire score.
- `strategy_risk_levels`: strategy risk levels. What they permit is not
  documented; do not read them as a trading entitlement.

Decoding is lenient, so a change in how the gateway encodes a value cannot fail
the call: integers accept JSON integers or integer strings and anything else
(null, booleans, floats, out-of-range values) becomes `0`; string fields,
approval values and strategy risk levels keep strings, turn null into `""` and
render any other value as compact JSON text; a map or list field holding
anything other than a JSON object / array becomes empty. The maps are `Dict`s,
whose iteration order is unspecified: sort the keys when the order matters.
"""
@nonstruct struct RiskAssessment
    risk::String
    pi::Int32
    approvals::Dict{String,String}
    re_authentication::String
    pi_end_at::Int64
    deadlines::Dict{String,Int64}
    risk_assessment_at::String
    score::Int32
    strategy_risk_levels::Vector{String}
end

function JSON.lift(::Type{RiskAssessment}, obj::AbstractDict)
    field(name) = get(obj, name, nothing)
    RiskAssessment(
        _lenient_string(field("risk")),
        _lenient_int32(field("pi")),
        _lenient_map(_lenient_string, String, field("approvals")),
        _lenient_string(field("re_authentication")),
        _lenient_int(field("pi_end_at")),
        _lenient_map(_lenient_int, Int64, field("deadlines")),
        _lenient_string(field("risk_assessment_at")),
        _lenient_int32(field("score")),
        _lenient_string_vec(field("strategy_risk_levels")),
    )
end
construct(::Type{RiskAssessment}, obj::JSONObject) = JSON.lift(RiskAssessment, obj)

# Upstream's maps are key-ordered; a `Dict` is not. Serialize (and show) them in
# key order so the output does not depend on hashing.
_key_sorted(d::Dict{String,V}) where {V} =
    JSON.Object{String,V}(key => d[key] for key in sort!(collect(keys(d))))

JSON.lower(value::RiskAssessment) = NamedTuple{fieldnames(RiskAssessment)}(Tuple(
    (item = getfield(value, field); item isa Dict ? _key_sorted(item) : item)
    for field in fieldnames(RiskAssessment)
))

function Base.show(io::IO, r::RiskAssessment)
    entries(d) = join(("$key: $(repr(value))" for (key, value) in _key_sorted(d)), ", ")
    print(
        io,
        "RiskAssessment(risk: ", repr(r.risk),
        ", pi: ", r.pi,
        ", approvals: {", entries(r.approvals), "}",
        ", re_authentication: ", repr(r.re_authentication),
        ", pi_end_at: ", r.pi_end_at,
        ", deadlines: {", entries(r.deadlines), "}",
        ", risk_assessment_at: ", repr(r.risk_assessment_at),
        ", score: ", r.score,
        ", strategy_risk_levels: ", r.strategy_risk_levels,
        ")",
    )
end

"""
Order charge fee
"""
struct OrderChargeFee
    code::String
    name::String
    fee::Float64
    currency::String
end

"""
Order charge item
"""
struct OrderChargeItem
    code::String
    name::String
    fees::Vector{OrderChargeFee}
end


"""
Order charge detail
"""
struct OrderChargeDetail
    total_charges::Union{Float64,Nothing}
    currency::String
    items::Vector{OrderChargeItem}
end

"""
Order history detail
"""
struct OrderHistoryDetail
    price::Float64
    quantity::Int64
    status::OrderStatus.T
    msg::String
    time::DateTime
end

"""
Order detail
"""
@kwarg struct OrderDetail
    order_id::String
    status::OrderStatus.T
    stock_name::String
    quantity::Int64
    executed_quantity::Int64
    price::Union{Float64,Nothing}
    executed_price::Union{Float64,Nothing}
    submitted_at::DateTime
    side::OrderSide.T
    symbol::String
    order_type::OrderType.T
    last_done::Union{Float64,Nothing}
    trigger_price::Union{Float64,Nothing}
    msg::String
    tag::OrderTag.T
    time_in_force::TimeInForceType.T
    expire_date::Union{Date,Nothing}
    updated_at::Union{DateTime,Nothing}
    trigger_at::Union{DateTime,Nothing}
    trailing_amount::Union{Float64,Nothing}
    trailing_percent::Union{Float64,Nothing}
    limit_offset::Union{Float64,Nothing}
    trigger_status::TriggerStatus.T
    currency::String
    outside_rth::OutsideRTH.T
    remark::String
    free_status::CommissionFreeStatus.T
    free_amount::Union{Float64,Nothing}
    free_currency::Union{String,Nothing}
    deductions_status::DeductionStatus.T
    deductions_amount::Union{Float64,Nothing}
    deductions_currency::Union{String,Nothing}
    platform_deducted_status::DeductionStatus.T
    platform_deducted_amount::Union{Float64,Nothing}
    platform_deducted_currency::Union{String,Nothing}
    history::Vector{OrderHistoryDetail}
    charge_detail::OrderChargeDetail
    multi_leg::Union{MultiLegInfo,Nothing}
    delayed_until::Union{DateTime,Nothing} # UTC+8, like submitted_at
    attached_orders::Vector{AttachedOrderDetail} = AttachedOrderDetail[]
end

function Base.show(io::IO, d::OrderDetail)
    println(io, "Order Details:")
    println(io, "  Order ID: ", d.order_id)
    println(io, "  Symbol: ", d.symbol, " (", d.stock_name, ")")
    println(io, "  Status: ", d.status)
    println(io, "  Side: ", d.side)
    println(io, "  Order Type: ", d.order_type)
    println(io, "  Submitted: ", d.quantity, " @ ", d.price)
    println(io, "  Executed: ", d.executed_quantity, " @ ", d.executed_price)
    println(io, "  Submitted At: ", d.submitted_at)
    println(io, "  Updated At: ", d.updated_at)
    println(io, "  Message: ", d.msg)
end

"""
Estimate max purchase quantity response
"""
struct EstimateMaxPurchaseQuantityResponse
    cash_max_qty::Int64
    margin_max_qty::Int64
end

"""
Frozen transaction fee
"""
struct FrozenTransactionFee
    currency::Currency.T
    frozen_transaction_fee::Float64
end

function construct(::Type{FrozenTransactionFee}, obj::JSONObject)
    FrozenTransactionFee(
        safeparse(Currency.T, obj.currency),
        safeparse(Float64, obj.frozen_transaction_fee),
    )
end

function Base.show(io::IO, fee::FrozenTransactionFee)
    print(io, "    - Currency: ", fee.currency, ", Fee: ", fee.frozen_transaction_fee)
end

"""
Submit order response
"""
struct SubmitOrderResponse
    order_id::String
end

"""
Cash info, including redeemable cash (`redemption_cash`) in this currency.
"""
struct CashInfo
    withdraw_cash::Float64
    available_cash::Float64
    frozen_cash::Float64
    settling_cash::Float64
    currency::Currency.T
    redemption_cash::Float64
end

CashInfo(withdraw_cash, available_cash, frozen_cash, settling_cash, currency) =
    CashInfo(withdraw_cash, available_cash, frozen_cash, settling_cash, currency, 0.0)

function construct(::Type{CashInfo}, obj::JSONObject)
    CashInfo(
        safeparse(Float64, obj.withdraw_cash),
        safeparse(Float64, obj.available_cash),
        safeparse(Float64, obj.frozen_cash),
        safeparse(Float64, obj.settling_cash),
        safeparse(Currency.T, obj.currency),
        safeparse(Float64, get(obj, :redemption_cash, nothing)),
    )
end

function Base.show(io::IO, info::CashInfo)
    println(io, "    - Currency: ", info.currency)
    println(io, "      Available: ", info.available_cash)
    println(io, "      Withdrawable: ", info.withdraw_cash)
    println(io, "      Frozen: ", info.frozen_cash)
    println(io, "      Settling: ", info.settling_cash)
    print(io, "      Redeemable: ", info.redemption_cash)
end

"""
Account balance
"""
struct AccountBalance
    total_cash::Float64
    max_finance_amount::Float64
    remaining_finance_amount::Float64
    risk_level::RiskLevel.T
    margin_call::Float64
    currency::Currency.T
    cash_infos::Vector{CashInfo}
    net_assets::Float64
    init_margin::Float64
    maintenance_margin::Float64
    buy_power::Float64
    frozen_transaction_fees::Vector{FrozenTransactionFee}
    market::Union{Market.T,Nothing}
end

function construct(::Type{AccountBalance}, obj::JSONObject)
    AccountBalance(
        safeparse(Float64, obj.total_cash),
        safeparse(Float64, obj.max_finance_amount),
        safeparse(Float64, obj.remaining_finance_amount),
        safeparse(RiskLevel.T, obj.risk_level),
        safeparse(Float64, obj.margin_call),
        safeparse(Currency.T, obj.currency),
        [construct(CashInfo, item) for item in obj.cash_infos],
        safeparse(Float64, obj.net_assets),
        safeparse(Float64, obj.init_margin),
        safeparse(Float64, obj.maintenance_margin),
        safeparse(Float64, obj.buy_power),
        [construct(FrozenTransactionFee, item) for item in obj.frozen_transaction_fees],
        haskey(obj, :market) && !isnothing(obj.market) ? safeparse(Market.T, obj.market) : nothing,
    )
end

function Base.show(io::IO, balance::AccountBalance)
    print(io, "Account Balance (", balance.currency)
    if !isnothing(balance.market)
        print(io, ", Market: ", balance.market)
    end
    println(io, "):")
    println(io, "  Net Assets: ", balance.net_assets)
    println(io, "  Total Cash: ", balance.total_cash)
    println(io, "  Buy Power: ", balance.buy_power)
    println(io, "  Risk Level: ", balance.risk_level)
    println(io, "  Margin Call: ", balance.margin_call)
    println(io, "  Initial Margin: ", balance.init_margin)
    println(io, "  Maintenance Margin: ", balance.maintenance_margin)
    println(io, "  Max Finance Amount: ", balance.max_finance_amount)
    println(io, "  Remaining Finance Amount: ", balance.remaining_finance_amount)

    println(io, "\n  Cash Details:")
    for info in balance.cash_infos
        println(io, info)
    end

    if !isempty(balance.frozen_transaction_fees)
        println(io, "\n  Frozen Transaction Fees:")
        for fee in balance.frozen_transaction_fees
            println(io, fee)
        end
    end
end

"""
Cash flow
"""
struct CashFlow
    transaction_flow_name::String
    direction::CashFlowDirection.T
    business_type::BalanceType.T
    balance::Float64
    currency::String
    business_time::DateTime
    symbol::Union{String,Nothing}
    description::String
end

function _cash_flow_datetime(val)
    if val isa DateTime
        return val
    elseif val isa Integer
        return unix2datetime(val)
    else
        sval = String(val)
        return all(isdigit, sval) ? unix2datetime(parse(Int64, sval)) : DateTime(sval)
    end
end

function construct(::Type{CashFlow}, obj::JSONObject)
    CashFlow(
        string(obj.transaction_flow_name),
        safeparse(CashFlowDirection.T, obj.direction),
        safeparse(BalanceType.T, obj.business_type),
        safeparse(Float64, obj.balance),
        string(obj.currency),
        _cash_flow_datetime(obj.business_time),
        haskey(obj, :symbol) && !isnothing(obj.symbol) ? string(obj.symbol) : nothing,
        haskey(obj, :description) && !isnothing(obj.description) ? string(obj.description) : "",
    )
end

_short_enum_name(e) = last(split(string(e), "."))
_count_label(n::Integer, singular::String, plural::String = string(singular, "s")) =
    string(n, " ", n == 1 ? singular : plural)

function Base.show(io::IO, flow::CashFlow)
    print(
        io,
        "CashFlow(",
        flow.business_time,
        ", ",
        _short_enum_name(flow.direction),
        ", ",
        flow.balance,
        " ",
        flow.currency,
        ", ",
        flow.transaction_flow_name,
    )
    if !isnothing(flow.symbol) && !isempty(flow.symbol)
        print(io, ", ", flow.symbol)
    end
    print(io, ")")
end

function Base.show(io::IO, ::MIME"text/plain", flows::Vector{CashFlow})
    println(io, "Cash Flows: ", length(flows))
    for flow in flows
        println(
            io,
            "  - ",
            flow.business_time,
            " | ",
            _short_enum_name(flow.direction),
            " | ",
            flow.balance,
            " ",
            flow.currency,
            " | ",
            flow.transaction_flow_name,
            !isnothing(flow.symbol) && !isempty(flow.symbol) ? " | $(flow.symbol)" : "",
        )
    end
end

"""
Fund position. `counter_id` is the full fund identifier (e.g. `UT/FD/HK0000384492`).
Legacy responses using the `symbol` key are still accepted without rewriting its value.
"""
@nonstruct struct FundPosition
    counter_id::String
    symbol_name::String
    currency::String
    holding_units::String
    current_net_asset_value::String
    cost_net_asset_value::String
    net_asset_value_day::String
end

function JSON.lift(::Type{FundPosition}, obj::AbstractDict)
    FundPosition(
        String(haskey(obj, "counter_id") ? obj["counter_id"] : obj["symbol"]),
        String(obj["symbol_name"]),
        String(obj["currency"]),
        String(obj["holding_units"]),
        String(obj["current_net_asset_value"]),
        String(obj["cost_net_asset_value"]),
        String(obj["net_asset_value_day"]),
    )
end

JSON.lower(pos::FundPosition) = NamedTuple{fieldnames(FundPosition)}(Tuple(
    getfield(pos, field) for field in fieldnames(FundPosition)
))

function Base.show(io::IO, pos::FundPosition)
    print(
        io,
        pos.counter_id,
        isempty(pos.symbol_name) ? "" : " ($(pos.symbol_name))",
        ": ",
        pos.holding_units,
        " units, NAV ",
        pos.current_net_asset_value,
        " ",
        pos.currency,
    )
end

"""
Fund position channel
"""
struct FundPositionChannel
    account_channel::String
    fund_info::Vector{FundPosition}
end

function Base.show(io::IO, channel::FundPositionChannel)
    print(io, channel.account_channel, ": ", _count_label(length(channel.fund_info), "fund"))
end

"""
Fund positions response
"""
struct FundPositionsResponse
    list::Vector{FundPositionChannel}
end

function Base.show(io::IO, resp::FundPositionsResponse)
    total = 0
    for channel in resp.list
        total += length(channel.fund_info)
    end
    print(
        io,
        "Fund Positions: ",
        _count_label(total, "fund"),
        " in ",
        _count_label(length(resp.list), "channel"),
    )
    for channel in resp.list
        println(io)
        print(io, "  - ", channel)
        for pos in channel.fund_info
            println(io)
            print(io, "    ", pos)
        end
    end
end

"""
Stock position
"""
struct StockPosition
    symbol::String
    symbol_name::String
    quantity::Float64
    available_quantity::Float64
    currency::String
    cost_price::Float64
    market::String  # 对应Python版本的Market类型
    init_quantity::Union{Float64,Nothing}
end

function Base.show(io::IO, pos::StockPosition)
    print(
        io,
        pos.symbol,
        isempty(pos.symbol_name) ? "" : " ($(pos.symbol_name))",
        ": qty ",
        pos.quantity,
        ", available ",
        pos.available_quantity,
        ", cost ",
        pos.cost_price,
        " ",
        pos.currency,
    )
end

"""
Stock position channel
"""
struct StockPositionChannel
    account_channel::String
    stock_info::Vector{StockPosition}
end

function Base.show(io::IO, channel::StockPositionChannel)
    print(io, channel.account_channel, ": ", _count_label(length(channel.stock_info), "stock"))
end

"""
Stock positions response
"""
struct StockPositionsResponse
    list::Vector{StockPositionChannel}
end

function Base.show(io::IO, resp::StockPositionsResponse)
    total = 0
    for channel in resp.list
        total += length(channel.stock_info)
    end
    print(
        io,
        "Stock Positions: ",
        _count_label(total, "stock"),
        " in ",
        _count_label(length(resp.list), "channel"),
    )
    for channel in resp.list
        println(io)
        print(io, "  - ", channel)
        for pos in channel.stock_info
            println(io)
            print(io, "    ", pos)
        end
    end
end

"""
Today execution response
"""
struct TodayExecutionResponse
    trades::Vector{Execution}
end

"""
History execution response
"""
struct ExecutionResponse
    trades::Vector{Execution}
    has_more::Bool
end

"""Paginated response from `GET /v3/trade/execution/all`."""
struct AllExecutionsResponse
    has_more::Bool
    trades::Vector{Execution}
end

# --- Request Option Structs ---

"""
Attached take-profit / stop-loss parameters for `SubmitOrderOptions.attached_params`.
`expire_time` is Unix seconds. The optional int32 `profit_taker_depth_level` /
`stop_loss_depth_level` select the bid/ask level for the submitted limit price
when `activate_order_type == OrderType.LIT`. Business validation is server-side.
"""
Base.@kwdef struct SubmitAttachedParams
    attached_order_type::AttachedOrderType.T
    profit_taker_price::Union{Dec64,Nothing} = nothing
    stop_loss_price::Union{Dec64,Nothing} = nothing
    time_in_force::Union{TimeInForceType.T,Nothing} = nothing
    expire_time::Union{Int64,Nothing} = nothing
    activate_order_type::Union{OrderType.T,Nothing} = nothing
    profit_taker_submit_price::Union{Dec64,Nothing} = nothing
    stop_loss_submit_price::Union{Dec64,Nothing} = nothing
    activate_rth::Union{OutsideRTH.T,Nothing} = nothing
    profit_taker_depth_level::Union{Int32,Nothing} = nothing
    stop_loss_depth_level::Union{Int32,Nothing} = nothing
end

"""
Attached parameters for `ReplaceOrderOptions.attached_params`. In addition to the
submit fields, accepts attached-order IDs, `cancel_all_attached`, `main_id`,
`quantity` and `market_price`. Omitted fields are not sent; explicit false/zero
are preserved. `expire_time` is Unix seconds; depth levels apply to LIT orders.
"""
Base.@kwdef struct ReplaceAttachedParams
    attached_order_type::AttachedOrderType.T
    profit_taker_price::Union{Dec64,Nothing} = nothing
    stop_loss_price::Union{Dec64,Nothing} = nothing
    time_in_force::Union{TimeInForceType.T,Nothing} = nothing
    expire_time::Union{Int64,Nothing} = nothing
    activate_order_type::Union{OrderType.T,Nothing} = nothing
    profit_taker_submit_price::Union{Dec64,Nothing} = nothing
    stop_loss_submit_price::Union{Dec64,Nothing} = nothing
    activate_rth::Union{OutsideRTH.T,Nothing} = nothing
    profit_taker_id::Union{Int64,Nothing} = nothing
    stop_loss_id::Union{Int64,Nothing} = nothing
    cancel_all_attached::Union{Bool,Nothing} = nothing
    main_id::Union{Int64,Nothing} = nothing
    quantity::Union{Dec64,Nothing} = nothing
    market_price::Union{Dec64,Nothing} = nothing
    profit_taker_depth_level::Union{Int32,Nothing} = nothing
    stop_loss_depth_level::Union{Int32,Nothing} = nothing
end

"""提交组合订单的一条腿：`symbol` + 正数 `ratio_quantity`。方向由 `strategy` 与订单 `side` 隐含决定，不看比例正负。"""
Base.@kwdef struct SubmitMultiLegOrderLeg
    symbol::String
    ratio_quantity::Float64
end

"""
提交多腿期权组合订单的参数（`POST /v1/trade/order/multileg`）。

`submitted_price` 对 LO 等限价类型必填；`client_request_id` 用于 10 分钟幂等控制。
`delayed_until` 是 UTC `DateTime`：服务端在该时刻自动提交，此前状态为
`DelayedNotReported`。必须晚于当前时间且不超过 90 天；多腿时间条件单仅支持 LO / MO。
"""
Base.@kwdef struct SubmitMultiLegOrderOptions
    side::OrderSide.T
    order_type::OrderType.T
    submitted_quantity::Int64
    strategy::MultiLegStrategy.T
    legs::Vector{SubmitMultiLegOrderLeg}
    submitted_price::Union{Float64,Nothing} = nothing
    remark::Union{String,Nothing} = nothing
    client_request_id::Union{String,Nothing} = nothing
    delayed_until::Union{DateTime,Nothing} = nothing
end

"""
Submit an order. `delayed_until` is a UTC `DateTime`, later than now and at most
90 days ahead (validated by the server). Until then the order remains in
`DelayedNotReported`. Omit it for a regular order. Optional `attached_params`
configures take-profit / stop-loss orders via `SubmitAttachedParams`.
"""
Base.@kwdef struct SubmitOrderOptions
    symbol::String
    order_type::OrderType.T
    side::OrderSide.T
    submitted_quantity::Int64
    time_in_force::TimeInForceType.T        # 订单有效期类型, Day - 当日有效, GTC - 撤单前有效, GTD - 到期前有效
    expire_date::Union{String,Nothing} = nothing  # 到期日, GTD 订单必填, format: YYYY-MM-DD
    submitted_price::Union{Float64,Nothing} = nothing
    remark::Union{String,Nothing} = nothing     # 备注 (最大 64 字符)
    trigger_price::Union{Float64,Nothing} = nothing     # 触发价格，例如：388.5, LIT / MIT 订单必填
    trigger_price_type::Union{TriggerPriceType.T,Nothing} = nothing
    limit_offset::Union{Float64,Nothing} = nothing      # 指定价差，例如 "1.2" 表示价差1.2USD(如果是美股), TSLPAMT/TSLPPCT 订单必填
    trailing_amount::Union{Float64,Nothing} = nothing   # 跟踪金额, TSLPAMT订单必填
    trailing_percent::Union{Float64,Nothing} = nothing  # 跟踪涨跌幅，单位为百分比，例如 "2.5" 表示 "2.5%", TSLPPCT 订单必填
    outside_rth::Union{OutsideRTH.T,String,Nothing} = nothing
    limit_depth_level::Union{Int,Nothing} = nothing
    trigger_count::Union{Int,Nothing} = nothing
    monitor_price::Union{Float64,Nothing} = nothing
    client_request_id::Union{String,Nothing} = nothing
    delayed_until::Union{DateTime,Nothing} = nothing
    attached_params::Union{SubmitAttachedParams,Nothing} = nothing
end

"""
Replace an order. `delayed_until` moves the submit time (UTC `DateTime`, later
than now and at most 90 days ahead). `clear_delayed_until=true` takes precedence
and turns it into a regular order. Leaving both unset preserves the condition.
Optional `attached_params::ReplaceAttachedParams` modifies attached orders.
"""
Base.@kwdef struct ReplaceOrderOptions
    order_id::String
    submitted_quantity::Int
    submitted_price::Union{Float64,Nothing} = nothing
    delayed_until::Union{DateTime,Nothing} = nothing
    clear_delayed_until::Bool = false
    attached_params::Union{ReplaceAttachedParams,Nothing} = nothing
end

Base.@kwdef struct GetHistoryExecutionsOptions
    symbol::Union{String,Nothing} = nothing
    start_at::Union{Date,Nothing} = nothing
    end_at::Union{Date,Nothing} = nothing
    page::Union{Int,Nothing} = nothing
end

Base.@kwdef struct GetTodayExecutionsOptions
    symbol::Union{String,Nothing} = nothing
end

Base.@kwdef struct GetAllExecutionsOptions
    symbol::Union{String,Nothing} = nothing
    order_id::Union{String,Nothing} = nothing
    start_at::Union{Date,DateTime,Nothing} = nothing
    end_at::Union{Date,DateTime,Nothing} = nothing
    page::Union{Int,Nothing} = nothing
end

Base.@kwdef struct GetHistoryOrdersOptions
    symbol::Union{String,Nothing} = nothing
    status::Union{Vector{OrderStatus.T},Nothing} = nothing
    side::Union{OrderSide.T,Nothing} = nothing
    start_at::Union{Date,Nothing} = nothing
    end_at::Union{Date,Nothing} = nothing
end

Base.@kwdef struct GetUSHistoryOrders
    symbol::Union{String,Nothing} = nothing
    side::OrderSide.T = OrderSide.UnknownSide
    start_at::Int64 = 0
    end_at::Int64 = 0
    query_type::Int = 0
    page::Int = 1
    limit::Int = 20
end
const QueryUSOrdersOptions = GetUSHistoryOrders

Base.@kwdef struct GetTodayOrdersOptions
    symbol::Union{String,Nothing} = nothing
    status::Union{Vector{OrderStatus.T},Nothing} = nothing
    side::Union{OrderSide.T,Nothing} = nothing
end

Base.@kwdef struct GetCashFlowOptions
    start_time::Int64
    end_time::Int64
    business_type::Union{Vector{BalanceType.T},Nothing} = nothing
    symbol::Union{String,Nothing} = nothing
    page::Union{Int,Nothing} = nothing
    size::Union{Int,Nothing} = nothing
end

Base.@kwdef struct GetFundPositionsOptions
    symbol::Union{Vector{String},Nothing} = nothing
end

Base.@kwdef struct GetStockPositionsOptions
    symbol::Union{String,Nothing} = nothing
end

Base.@kwdef struct EstimateMaxPurchaseQuantityOptions
    symbol::String
    order_type::OrderType.T
    side::OrderSide.T
    price::Union{Float64,Nothing} = nothing
end

# --- Push Event Types ---
struct PushEvent{T}
    topic::TopicType.T
    data::T
end

end # module
