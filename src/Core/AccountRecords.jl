export BankCardStatus, BankCardWitnessState, BankCardBindState, AuthorizationStatus,
    StockTransferInState, StockTransferOutState, TransferStockState, APP_STATE_NOTICED,
    RewardType, RewardDetailKind, RewardStatus, RewardDeliverStatus, CouponStatus,
    DepositState, WithdrawalState, CouponTargetType, IpoCouponTargetType,
    CommissionUnlimitedType, QuoteInvestorType, CouponOrderType,
    GetStockTransfersInOptions, GetStockTransfersOutOptions, GetRewardRecordsOptions,
    GetCouponsOptions, GetDepositsOptions, GetWithdrawalsOptions,
    BankCardAuthorization, BankCard, EddaApplication, TransferStock, StockTransferIn,
    StockTransferInResponse, StockTransferOut, RewardRecord, RewardRecordsResponse,
    CouponCommission, CouponAiBenefit, CouponCash, CouponCoffeeStore, CouponCoffee,
    CouponCryptoCounter, CouponCryptoFallback, CouponCrypto, CouponFinanceInterest,
    CouponFundDeduct, CouponQuote, CouponIpo, CouponIpoCommission, CouponIpoInterest,
    CouponPlatformFeeDeduct, CouponStockCounter, CouponStockFallback, CouponStock,
    CouponStockFragment, Coupon, CouponsResponse, CouponOrder, Deposit, DepositsResponse,
    Withdrawal, WithdrawalsResponse, DepositDetail, WithdrawalProgressSubStep,
    WithdrawalProgressStep, WithdrawalDetail

@enumx BankCardStatus Unknown=-1 Unverified=0 UnderReview=1 Verified=2
@enumx BankCardWitnessState Unknown=-1 NotRequired=1 Pending=2 Witnessed=3
@enumx BankCardBindState Unknown=-1 Binding=0 Bound=1 Failed=2
@enumx AuthorizationStatus Unknown=-1 Unauthorized=0 Authorized=1 Authorizing=2 Failed=3

@enumx StockTransferInState begin
    Unknown = -1
    Submitted = 0
    Cancelled = 1
    Completed = 3
    Processing = 5
    PartiallyCompleted = 7
    Failed = 8
end

@enumx StockTransferOutState begin
    Unknown = -1
    Submitted = 0
    Processing = 1
    Executing = 2
    Completed = 3
    Cancelled = 4
    PartiallyCompleted = 5
    Failed = 6
    Rejected = 7
end

@enumx TransferStockState Unknown=-1 Processing=0 Succeeded=1 Failed=2
@enumx RewardType Unknown=-1 Cash=0 Gift=1 Coupon=2 Task=3
@enumx RewardDetailKind None Cash Card Prize

@enumx RewardStatus begin
    Unknown = -1
    Upcoming = 0
    Cancelled = 1
    ExitedActivity = 2
    Unclaimed = 8
    Issuing = 10
    Issued = 12
    Failed = 13
    Exchanged = 16
    Expired = 17
    Refunded = 18
end

@enumx RewardDeliverStatus begin
    Unknown = -1
    NotActivated = 0
    ActivatedOrShipping = 1
    Consumed = 2
    EVoucherActivating = 5
    EVoucherExpired = 6
    EVoucherInvalid = 7
    AddressMissing = 8
    AddressFilled = 9
    Shipping = 10
end

@enumx CouponStatus Unknown=-1 Unused=0 Used=1 Expired=2 Redeeming=3 InUse=4 Processing=5
@enumx DepositState Unknown=-1 Processing=0 Credited=1 Failed=2 Cancelled=3 Invalidated=4 Rejected=5

@enumx WithdrawalState begin
    Unknown = -1
    Submitted = 0
    Processing = 1
    Rejected = 2
    Cancelled = 3
    Remitted = 4
    Failed = 5
    Refunded = 6
    ApprovedAwaitingPayout = 7
    LargeAmountReview = 8
    ChangePendingApproval = 9
    DeletionPendingApproval = 10
    Deleted = 11
    RejectionPendingApproval = 12
    AwaitingConfirmation = 15
end

@enumx CouponTargetType Unknown=-1 Stock=0 UsOption=1 HkWarrant=2 Etf=3 Lof=4
@enumx IpoCouponTargetType Unknown=-1 Financing=1 Cash=2

"""
Commission coupon terms: `Proportionate` is time-limited free commission,
`Full` is a rebate, `Lifetime` is a deduction, `ByAmountPer` is a fixed amount
per use, and `ByRatePer` is a per-use discount capped at `amount_limit`.
"""
@enumx CommissionUnlimitedType Unknown=-1 Proportionate=0 Full=1 Lifetime=2 ByAmountPer=6 ByRatePer=7
@enumx QuoteInvestorType Unknown=-1 Any=0 NonProfessional=1 Professional=2
@enumx CouponOrderType Locked Settled

"""Transfer application `app_state` when the user has notified the other broker."""
const APP_STATE_NOTICED = "noticed"

Base.@kwdef struct GetStockTransfersOptions{State<:Union{StockTransferInState.T,StockTransferOutState.T}}
    market::Union{String,Nothing} = nothing
    state::Union{State,Nothing} = nothing
    start::Union{DateTime,Nothing} = nothing
    end_::Union{DateTime,Nothing} = nothing
    page::Union{Int,Nothing} = nothing
    size::Union{Int,Nothing} = nothing
end

"""Transfer-in filters: `market`, `state` (`StockTransferInState.T`), `start` / `end_` (UTC), `page`, `size`. Unset or `Unknown` state lists all states."""
const GetStockTransfersInOptions = GetStockTransfersOptions{StockTransferInState.T}

"""Transfer-out filters: `market`, `state` (`StockTransferOutState.T`), `start` / `end_` (UTC), `page`, `size`. Unset or `Unknown` state lists all states."""
const GetStockTransfersOutOptions = GetStockTransfersOptions{StockTransferOutState.T}

Base.@kwdef struct GetRewardRecordsOptions
    page::Union{Int,Nothing} = nothing
    page_size::Union{Int,Nothing} = nothing
    reward_type::Union{RewardType.T,Nothing} = nothing
end

Base.@kwdef struct GetCouponsOptions
    page::Union{Int,Nothing} = nothing
    page_size::Union{Int,Nothing} = nothing
    expired::Bool = false
    card_type::Union{String,Nothing} = nothing
end

"""Deposit filters. `start` / `end_` are UTC; `size` defaults to 20 and cannot exceed 20."""
Base.@kwdef struct GetDepositsOptions
    page::Union{Int,Nothing} = nothing
    size::Union{Int,Nothing} = nothing
    states::Vector{DepositState.T} = DepositState.T[]
    currencies::Vector{String} = String[]
    start::Union{DateTime,Nothing} = nothing
    end_::Union{DateTime,Nothing} = nothing
end

"""Withdrawal filters. `start` / `end_` are UTC; `size` defaults to 20 and cannot exceed 50."""
Base.@kwdef struct GetWithdrawalsOptions
    page::Union{Int,Nothing} = nothing
    size::Union{Int,Nothing} = nothing
    start::Union{DateTime,Nothing} = nothing
    end_::Union{DateTime,Nothing} = nothing
end

abstract type _AccountRecord end
const _AccountTime = Union{DateTime,Nothing}
const _AccountAmount = Union{Dec128,Nothing}
const _AccountCode = Union{Int32,Nothing}

struct BankCardAuthorization <: _AccountRecord
    flow_id::String
    name::String
    currency::String
    status::AuthorizationStatus.T
    status_raw::_AccountCode
    message::String
    is_support::Bool
    max_amount::_AccountAmount
    max_amount_unlimited::Bool
    daily_max_count::Union{Int64,Nothing}
    daily_max_count_unlimited::Bool
    expiry_date::_AccountTime
    long_term_valid::Bool
    doc_reviewing::Bool
    no_prior_deposit_reviewing::Bool
end

"""Linked bank card. `bind_fail_reason` is empty when no reason is reported."""
struct BankCard <: _AccountRecord
    id::String
    bank_id::String
    bank::String
    bank_en::String
    bank_code::String
    account::String
    account_type::String
    country::String
    country_display::String
    region::String
    region_name::String
    swift_code::String
    remark::String
    status::BankCardStatus.T
    status_raw::_AccountCode
    witness_state::BankCardWitnessState.T
    witness_state_raw::_AccountCode
    support_witness::Bool
    bind_state::BankCardBindState.T
    bind_state_raw::_AccountCode
    bind_tip::String
    withdraw_fee::String
    created_at::_AccountTime
    auth_list::Vector{BankCardAuthorization}
    bind_fail_reason::String
end

BankCard(fields::Vararg{Any,24}) = BankCard(fields..., "")

struct EddaApplication <: _AccountRecord
    id::String
    flow_id::String
    name::String
    currency::String
    status::AuthorizationStatus.T
    status_raw::_AccountCode
    message::String
    created_at::_AccountTime
    updated_at::_AccountTime
end

struct TransferStock <: _AccountRecord
    code::String
    name::String
    name_en::String
    market::String
    counter_id::String
    amount::_AccountAmount
    currency::String
    cost::_AccountAmount
    state_code::TransferStockState.T
    state_code_raw::_AccountCode
    street_amount::_AccountAmount
    nominee_amount::_AccountAmount
    own_amount::_AccountAmount
    certificate_count::Int64
    position_side::String
end

"""Incoming transfer application. `agree_at`, `refuse_at` and `cancel_at` are UTC or `nothing`."""
struct StockTransferIn <: _AccountRecord
    id::String
    order_id::String
    market::String
    broker::String
    broker_id::String
    broker_en::String
    broker_code::String
    account::String
    state::String
    state_code::StockTransferInState.T
    state_code_raw::_AccountCode
    app_state::String
    can_modify::Bool
    created_at::_AccountTime
    updated_at::_AccountTime
    process_at::_AccountTime
    exec_at::_AccountTime
    remark::String
    reason::String
    stocks::Vector{TransferStock}
    agree_at::_AccountTime
    refuse_at::_AccountTime
    cancel_at::_AccountTime
end

StockTransferIn(fields::Vararg{Any,20}) = StockTransferIn(fields..., nothing, nothing, nothing)

struct StockTransferInResponse <: _AccountRecord
    records::Vector{StockTransferIn}
    total::Int64
end

struct StockTransferOut <: _AccountRecord
    id::String
    order_id::String
    market::String
    broker::String
    broker_id::String
    broker_en::String
    broker_code::String
    account::String
    state::String
    state_code::StockTransferOutState.T
    state_code_raw::_AccountCode
    app_state::String
    created_at::_AccountTime
    updated_at::_AccountTime
    process_at::_AccountTime
    exec_at::_AccountTime
    agree_at::_AccountTime
    refuse_at::_AccountTime
    cancel_at::_AccountTime
    remark::String
    reason::String
    stocks::Vector{TransferStock}
end

"""A flattened reward record; `detail_kind` identifies the cash, card, or prize object."""
struct RewardRecord <: _AccountRecord
    reward_type::RewardType.T
    reward_type_raw::_AccountCode
    detail_kind::RewardDetailKind.T
    record_id::String
    activity_title::String
    title::String
    description::String
    card_type::String
    card_status::CouponStatus.T
    card_status_raw::_AccountCode
    prize_type::_AccountCode
    amount::_AccountAmount
    currency::String
    status::RewardStatus.T
    status_raw::_AccountCode
    deliver_status::RewardDeliverStatus.T
    deliver_status_raw::_AccountCode
    exit_status::Int32
    send_time::_AccountTime
    start_time::_AccountTime
    end_time::_AccountTime
    effective_time::_AccountTime
    receive_deadline::_AccountTime
end

struct RewardRecordsResponse <: _AccountRecord
    list::Vector{RewardRecord}
    total::Int64
end

"""Commission coupon terms. `commission_duration` is in seconds."""
struct CouponCommission <: _AccountRecord
    markets::Vector{String}
    rebate_rate::String
    bz_types::Vector{CouponTargetType.T}
    bz_types_raw::Vector{Int32}
    commission_balance::_AccountAmount
    commission_duration::Int64
    unlimited::CommissionUnlimitedType.T
    unlimited_raw::_AccountCode
    commission_expired_time::_AccountTime
    usage_count::Int64
    lave_usage_count::Int64
    settlement_model::String
    amount_limit::Int64
    superposition::Bool
end

"""AI benefit coupon terms. `benefit_days` is in days."""
struct CouponAiBenefit <: _AccountRecord
    benefit_days::Int32
    benefit_start::_AccountTime
    benefit_end::_AccountTime
    benefit_tag::String
end

struct CouponCash <: _AccountRecord
    receive_duration::Int64
end

struct CouponCoffeeStore <: _AccountRecord
    store_id::Int64
    store_name::String
end

"""Coffee coupon terms. `coupon_no` is the voucher template code, not a personal redemption code."""
struct CouponCoffee <: _AccountRecord
    coupon_channel::String
    coupon_id::String
    coupon_no::String
    is_available_all_store::Bool
    period_type::String
    settled_store_id::Int64
    store_id_list::Vector{Int64}
    store_list::Vector{CouponCoffeeStore}
    threshold::Int64
    use_limit::String
end

struct CouponCryptoCounter <: _AccountRecord
    counter_id::String
end

struct CouponCryptoFallback <: _AccountRecord
    enabled::Bool
    counter_id::String
end

struct CouponCrypto <: _AccountRecord
    fallback::CouponCryptoFallback
    optional_counters::Vector{CouponCryptoCounter}
end

struct CouponFinanceInterest <: _AccountRecord
    discount_mode::Int32
    discount_rate::_AccountAmount
    superposition::Bool
end

struct CouponFundDeduct <: _AccountRecord
    max_risk_level::Int32
    min_order_amount::String
    order_types::Vector{String}
    underlying_type::String
    underlying_values::Vector{String}
    underlying_names::Vector{String}
end

"""Quote or fundamental coupon terms. `quote_duration` is in seconds."""
struct CouponQuote <: _AccountRecord
    current_end_time::_AccountTime
    inapplicable::Bool
    investor_type::QuoteInvestorType.T
    investor_type_raw::_AccountCode
    manual_activate::Bool
    markets::Vector{String}
    member_investor_type::Int32
    pair_spu_no::String
    quote_duration::Int64
    quote_market::String
    quote_tags::Vector{String}
    superposition::Bool
end

struct CouponIpo <: _AccountRecord
    subscription_id::String
end

struct CouponIpoCommission <: _AccountRecord
    bz_types::Vector{IpoCouponTargetType.T}
    bz_types_raw::Vector{Int32}
    counter_id::String
    counter_name::String
    financing_limit::String
end

"""IPO interest coupon terms. `discount_rate` is an annual rate."""
struct CouponIpoInterest <: _AccountRecord
    discount_rate::String
end

struct CouponPlatformFeeDeduct <: _AccountRecord
    bz_types::Vector{CouponTargetType.T}
    bz_types_raw::Vector{Int32}
    counter_id::String
    counter_name::String
    markets::Vector{String}
    usage_count::Int64
    lave_usage_count::Int64
    superposition::Bool
end

struct CouponStockCounter <: _AccountRecord
    counter_id::String
    shares::String
end

struct CouponStockFallback <: _AccountRecord
    enabled::Bool
    fallback_type::String
    counter_id::String
    shares::String
end

struct CouponStock <: _AccountRecord
    counter_id::String
    counter_name::String
    amount::_AccountAmount
    redemption_type::String
    send_way::String
    optional_counters::Vector{CouponStockCounter}
    fallback::CouponStockFallback
end

struct CouponStockFragment <: _AccountRecord
    counter_id::String
    counter_name::String
    market::String
    markets::Vector{String}
    underlying_type::CouponTargetType.T
    underlying_type_raw::_AccountCode
    amounts::Dict{String,String}
end

"""A coupon with optional, type-specific terms. `no_expiry` distinguishes no expiry from a missing `end_time`."""
struct Coupon <: _AccountRecord
    card_id::String
    card_type::String
    title::String
    title_sec::String
    description::String
    detail::String
    card_status::CouponStatus.T
    card_status_raw::_AccountCode
    start_time::_AccountTime
    end_time::_AccountTime
    no_expiry::Bool
    activate_time::_AccountTime
    amount::_AccountAmount
    currency::String
    available_trade_session::String
    trade_sessions::Vector{String}
    subscription_id::String
    ai_benefit::Union{CouponAiBenefit,Nothing}
    cash::Union{CouponCash,Nothing}
    coffee_coupon::Union{CouponCoffee,Nothing}
    commission::Union{CouponCommission,Nothing}
    crypto::Union{CouponCrypto,Nothing}
    finance_interest::Union{CouponFinanceInterest,Nothing}
    fund_deduct::Union{CouponFundDeduct,Nothing}
    fundamental::Union{CouponQuote,Nothing}
    ipo::Union{CouponIpo,Nothing}
    ipo_commission::Union{CouponIpoCommission,Nothing}
    ipo_interest::Union{CouponIpoInterest,Nothing}
    platform_fee_deduct::Union{CouponPlatformFeeDeduct,Nothing}
    var"quote"::Union{CouponQuote,Nothing}
    stock::Union{CouponStock,Nothing}
    stock_fragment::Union{CouponStockFragment,Nothing}
end

struct CouponsResponse <: _AccountRecord
    top_list::Vector{Coupon}
    list::Vector{Coupon}
    bottom_list::Vector{Coupon}
    total::Int64
    expired_count::Int64
end

struct CouponOrder <: _AccountRecord
    order_id::String
    state::String
    state_val::String
    executed_price::_AccountAmount
    executed_quantity::_AccountAmount
    currency::String
    settlement_currency::String
    rebate::_AccountAmount
    rebate_dt::String
end

struct Deposit <: _AccountRecord
    id::String
    created_at::_AccountTime
    updated_at::_AccountTime
    currency::String
    amount::_AccountAmount
    receivable_amount::_AccountAmount
    state::String
    state_code::DepositState.T
    state_code_raw::_AccountCode
    sub_state_code::Int32
    bank_operation_type_id::String
    bank_operation_type_name::String
    reference_no::String
    can_cancel::Bool
    user_bank_swift_code::String
    voucher_count::Int64
end

"""A deposit page. `has_more` indicates a full page; it does not guarantee another record exists."""
struct DepositsResponse <: _AccountRecord
    items::Vector{Deposit}
    has_more::Bool
end

struct Withdrawal <: _AccountRecord
    id::String
    order_id::String
    created_at::_AccountTime
    currency::String
    amount::_AccountAmount
    fee::_AccountAmount
    settlement_amount::_AccountAmount
    state_code::WithdrawalState.T
    state_code_raw::_AccountCode
    raw_state::String
    state_description::String
    bank_account::String
    display_bank_account::String
    user_bank_swift_code::String
    account_channel::String
end

"""A withdrawal page. `has_more` indicates a full page; it does not guarantee another record exists."""
struct WithdrawalsResponse <: _AccountRecord
    list::Vector{Withdrawal}
    total::Int64
    has_more::Bool
end

"""
Deposit record details returned by `deposit_detail`.
`remark` is the trimmed reviewer note only when `client_to_see_remark` is true,
the deposit is not credited, and the note is non-blank; staff-only notes are
dropped during decoding. Receipt images and `modify_template` are not modelled.
"""
struct DepositDetail <: _AccountRecord
    id::String
    order_id::String
    bill_id::String
    created_at::_AccountTime
    updated_at::_AccountTime
    account_at::_AccountTime
    currency::String
    amount::_AccountAmount
    receivable_amount::_AccountAmount
    fee::_AccountAmount
    state::String
    state_code::DepositState.T
    state_code_raw::_AccountCode
    sub_state_code::Int32
    remark::Union{String,Nothing}
    client_to_see_remark::Bool
    bank_operation_type_id::String
    bank_operation_type_name::String
    reference_no::String
    channel_serial_no::String
    can_cancel::Bool
    can_reminder::Bool
    account_channel::String
    account_no::String
    lb_bank_name::String
    lb_bank_account::String
    lb_bank_code::String
    lb_bank_addr::String
    lb_bank_user_name::String
    fps_account::String
    to_bank_id::String
    to_bank_name::String
    user_bank_name::String
    user_bank_account::String
    user_bank_swift_code::String
    user_card_id::String
    ant_user_bank_name::String
    modify_fields::Vector{String}
    need_modify_field_type::Int32
    voucher_count::Int64
end

"""One sub-step of a withdrawal progress step."""
struct WithdrawalProgressSubStep <: _AccountRecord
    node::String
    title::String
    time::_AccountTime
end

"""One step of a withdrawal's progress (applied, reviewed, remitted, …)."""
struct WithdrawalProgressStep <: _AccountRecord
    node::String
    phase::String
    title::String
    desc::String
    state::Int32
    time::_AccountTime
    estimate_time::_AccountTime
    estimate_desc::String
    sub_steps::Vector{WithdrawalProgressSubStep}
end

"""
Withdrawal record details returned by `withdrawal_detail`.
Personal payee details (`name`, `bank_account_name`, `payee_address`) and card-change
history (`records`, `to_be_changed_card`) are not modelled.
"""
struct WithdrawalDetail <: _AccountRecord
    id::String
    order_id::String
    external_order_no::String
    created_at::_AccountTime
    updated_at::_AccountTime
    currency::String
    amount::_AccountAmount
    fee::_AccountAmount
    mmf_fee::_AccountAmount
    settlement::String
    state_code::WithdrawalState.T
    state_code_raw::_AccountCode
    state_description::String
    admin_remark::String
    statement_remark::String
    apply_type::Int32
    payment_method::String
    account_channel::String
    securities_account::String
    card_id::String
    bank::String
    bank_en::String
    account::String
    swift_code::String
    can_edit_address::Bool
    can_edit_card::Bool
    progress::Vector{WithdrawalProgressStep}
end

_account_number(value) = value isa AbstractString ? tryparse(Float64, strip(value)) : value

function _account_int(::Type{T}, value) where {T<:Integer}
    if value isa AbstractString
        integer = tryparse(T, strip(value))
        isnothing(integer) || return integer
        value = _account_number(value)
    end
    value isa Real && !(value isa Bool) && isinteger(value) || return nothing
    typemin(T) <= value <= typemax(T) ? T(value) : nothing
end

function _account_rfc3339(value::AbstractString)
    parts = match(r"\A([0-9]{4}-[0-9]{2}-[0-9]{2})[Tt]([0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.[0-9]+)?(?:[Zz]|([+-])([0-9]{2}):([0-9]{2}))?\z", value)
    isnothing(parts) && return nothing
    day, clock, sign, hours, minutes = parts.captures
    timestamp = tryparse(DateTime, string(day, 'T', clock), dateformat"yyyy-mm-ddTHH:MM:SS")
    isnothing(timestamp) && return nothing
    seconds = round(Int64, datetime2unix(timestamp))
    isnothing(sign) && return seconds
    hour, minute = parse(Int, hours), parse(Int, minutes)
    hour < 24 && minute < 60 || return nothing
    offset = 3600 * hour + 60 * minute
    sign == "+" ? seconds - offset : seconds + offset
end

const _ACCOUNT_TIME_MIN = 946_684_800
const _ACCOUNT_TIME_MAX = 4_102_444_800
const _ACCOUNT_TIME_MS_THRESHOLD = 1_000_000_000_000

function _account_seconds(value)
    seconds = if value isa AbstractString
        integer = tryparse(Int64, strip(value))
        isnothing(integer) ? _account_rfc3339(strip(value)) : integer
    elseif value isa AbstractFloat
        _account_int(Int64, trunc(value))
    else
        _account_int(Int64, value)
    end
    isnothing(seconds) && return nothing
    seconds > _ACCOUNT_TIME_MS_THRESHOLD ? div(seconds, 1000) : seconds
end

const _COUPON_TARGET_CODES = Dict("StockTrade" => 0, "UsStockOptions" => 1,
    "HkStockWarrant" => 2, "ETF" => 3, "LOF" => 4)
const _IPO_COUPON_TARGET_CODES = Dict("FinancingIPO" => 1, "CashIPO" => 2)
const _COMMISSION_UNLIMITED_CODES = Dict("Proportionate" => 0, "Full" => 1,
    "Lifetime" => 2, "ByAmountPer" => 6, "ByRatePer" => 7)
const _QUOTE_INVESTOR_CODES = Dict("INVESTOR_TYPE_ANY" => 0,
    "INVESTOR_TYPE_NON_PROFESSIONAL" => 1, "INVESTOR_TYPE_PROFESSIONAL" => 2)

_account_named_code(::Type, value) = nothing
_account_named_code(::Type{CouponTargetType.T}, value) = get(_COUPON_TARGET_CODES, value, nothing)
_account_named_code(::Type{IpoCouponTargetType.T}, value) = get(_IPO_COUPON_TARGET_CODES, value, nothing)
_account_named_code(::Type{CommissionUnlimitedType.T}, value) = get(_COMMISSION_UNLIMITED_CODES, value, nothing)
_account_named_code(::Type{QuoteInvestorType.T}, value) = get(_QUOTE_INVESTOR_CODES, value, nothing)

function _account_code(::Type{T}, value) where {T<:EnumX.Enum}
    if value isa AbstractString
        text = strip(value)
        named = _account_named_code(T, text)
        isnothing(named) || return Int32(named)
        for item in instances(T)
            Int32(item) != -1 && string(item) == text && return Int32(item)
        end
    end
    _account_int(Int32, value)
end

function _account_enum(::Type{T}, code) where {T<:EnumX.Enum}
    for item in instances(T)
        Int32(item) === code && return item
    end
    T(-1)
end

_account_array(value) = value isa AbstractVector ? value : ()
_account_get(obj, field) = get(obj, field, nothing)

_account_value(::Type{String}, value) =
    isnothing(value) ? "" : value isa AbstractString ? String(value) : JSON.json(value)

function _account_value(::Type{Bool}, value)
    value isa AbstractString && lowercase(strip(value)) == "true" && return true
    number = _account_number(value)
    number isa Real && isfinite(number) && !iszero(number)
end

_account_value(::Type{T}, value) where {T<:Integer} = something(_account_int(T, value), zero(T))
_account_value(::Type{Union{T,Nothing}}, value) where {T<:Integer} = _account_int(T, value)

function _account_value(::Type{_AccountAmount}, value)
    value isa Bool && return nothing
    value isa Union{AbstractString,Real} || return nothing
    text = value isa AbstractString ? replace(strip(value), ',' => "") : string(value)
    amount = tryparse(Dec128, text)
    isnothing(amount) || !isfinite(amount) ? nothing : amount
end

function _account_value(::Type{_AccountTime}, value)
    seconds = _account_seconds(value)
    !isnothing(seconds) && _ACCOUNT_TIME_MIN <= seconds < _ACCOUNT_TIME_MAX ?
        unix2datetime(seconds) : nothing
end

_account_value(::Type{T}, value) where {T<:EnumX.Enum} = _account_enum(T, _account_code(T, value))
_account_value(::Type{Vector{T}}, value) where {T} =
    T[_account_value(T, entry) for entry in _account_array(value)]
_account_value(::Type{Vector{T}}, value) where {T<:_AccountRecord} =
    T[construct(T, entry) for entry in _account_array(value) if entry isa JSONObject]
_account_value(::Type{Vector{T}}, value) where {T<:EnumX.Enum} =
    T[_account_enum(T, code) for code in _account_codes(T, value)]
_account_codes(::Type{T}, value) where {T} = Int32[
    code for entry in _account_array(value) for code in (_account_code(T, entry),) if !isnothing(code)
]
_account_value(::Type{T}, value) where {T<:_AccountRecord} =
    value isa JSONObject ? construct(T, value) : _account_record(T, (;))
_account_value(::Type{Union{T,Nothing}}, value) where {T<:_AccountRecord} =
    value isa JSONObject ? construct(T, value) : nothing
_account_value(::Type{Dict{String,String}}, value) = Dict{String,String}(
    key => _account_value(String, entry) for (key, entry) in (value isa JSONObject ? pairs(value) : ())
)

_account_wire(::Type, obj, field) = _account_get(obj, field)

function _account_wire(::Type{T}, obj, field) where {T<:Union{TransferStock,Withdrawal,WithdrawalDetail}}
    field === :state_code && return get(obj, :state, _account_get(obj, :state_code))
    field === :progress && T === WithdrawalDetail && return get(obj, :items, _account_get(obj, :progress))
    _account_get(obj, field)
end

function _account_wire(::Type{WithdrawalProgressStep}, obj, field)
    field === :sub_steps && return get(obj, :sub_items, _account_get(obj, :sub_steps))
    _account_get(obj, field)
end

function _account_wire(::Type{T}, obj, field) where {T<:Union{StockTransferIn,StockTransferOut}}
    field === :broker_code && return _account_get(obj, :code)
    field === :broker_en && T === StockTransferOut && return _account_get(obj, :name_en)
    _account_get(obj, field)
end

function _account_field(::Type{T}, obj, index) where {T<:_AccountRecord}
    field = fieldname(T, index)
    field_type = fieldtype(T, index)
    if field_type === _AccountCode || field_type === Vector{Int32}
        name = string(field)
        if endswith(name, "_raw") && !haskey(obj, field)
            code_field = Symbol(chopsuffix(name, "_raw"))
            code_type = fieldtype(T, code_field)
            wire = _account_wire(T, obj, code_field)
            return field_type === _AccountCode ? _account_code(code_type, wire) :
                _account_codes(eltype(code_type), wire)
        end
    end
    _account_value(field_type, _account_wire(T, obj, field))
end

function _account_record(::Type{T}, obj, overrides = (;)) where {T<:_AccountRecord}
    T(ntuple(Val(fieldcount(T))) do index
        field = fieldname(T, index)
        haskey(overrides, field) ? getproperty(overrides, field) : _account_field(T, obj, index)
    end...)
end

construct(::Type{T}, obj::JSONObject) where {T<:_AccountRecord} = _account_record(T, obj)

function construct(::Type{BankCardAuthorization}, obj::JSONObject)
    maximum = _account_value(_AccountAmount, _account_get(obj, :max_amount))
    daily_count = _account_int(Int64, _account_get(obj, :daily_max_count))
    _account_record(BankCardAuthorization, obj, (
        max_amount = maximum == 0 ? nothing : maximum,
        daily_max_count = daily_count == 0 ? nothing : daily_count,
    ))
end

function construct(::Type{RewardRecord}, obj::JSONObject)
    code = _account_code(RewardType.T, _account_get(obj, :reward_type))
    for (field, reward_type, detail_kind) in (
        (:cash, RewardType.Cash, RewardDetailKind.Cash),
        (:card, RewardType.Coupon, RewardDetailKind.Card),
        (:prize, RewardType.Gift, RewardDetailKind.Prize),
    )
        detail = _account_get(obj, field)
        detail isa JSONObject || continue
        return _account_record(RewardRecord, detail, (; reward_type, detail_kind, reward_type_raw = code))
    end
    _account_record(RewardRecord, (;), (
        reward_type = _account_enum(RewardType.T, code),
        detail_kind = RewardDetailKind.None,
        reward_type_raw = code,
    ))
end

function construct(::Type{Coupon}, obj::JSONObject)
    seconds = _account_seconds(_account_get(obj, :end_time))
    no_expiry = _account_value(Bool, _account_get(obj, :no_expiry)) ||
        (!isnothing(seconds) && seconds >= _ACCOUNT_TIME_MAX)
    _account_record(Coupon, obj, (; no_expiry))
end

function construct(::Type{Deposit}, obj::JSONObject)
    vouchers = get(obj, :vouchers, _account_get(obj, :voucher_count))
    voucher_count = vouchers isa AbstractVector ? length(vouchers) : _account_value(Int64, vouchers)
    _account_record(Deposit, obj, (; voucher_count))
end

function construct(::Type{DepositDetail}, obj::JSONObject)
    vouchers = get(obj, :vochers, get(obj, :vouchers, _account_get(obj, :voucher_count)))
    voucher_count = vouchers isa AbstractVector ? length(vouchers) : _account_value(Int64, vouchers)

    state_wire = _account_get(obj, :state_code)
    has_raw = haskey(obj, :state_code_raw)
    if isnothing(state_wire) && !has_raw
        state_code = DepositState.Processing
        state_code_raw = Int32(DepositState.Processing)
    else
        state_code = _account_value(DepositState.T, state_wire)
        state_code_raw = has_raw ? _account_int(Int32, _account_get(obj, :state_code_raw)) :
            _account_code(DepositState.T, state_wire)
    end

    client_to_see_remark = _account_value(Bool, _account_get(obj, :client_to_see_remark))
    raw_remark = strip(_account_value(String, _account_get(obj, :remark)))
    visible = client_to_see_remark && state_code_raw !== Int32(DepositState.Credited)
    remark = (visible && !isempty(raw_remark)) ? String(raw_remark) : nothing

    _account_record(DepositDetail, obj, (;
        state_code,
        state_code_raw,
        remark,
        client_to_see_remark,
        voucher_count,
    ))
end
