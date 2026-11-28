module Calendar

using Dates

using ..Config
using ..Client
using ..Errors
using ..Utils: construct
using ..CalendarProtocol

export CalendarContext, finance_calendar

"""
    CalendarContext(config::Config.Settings)

财务日历上下文。无 WebSocket 连接，所有方法都是同步 HTTP 调用。
"""
struct CalendarContext
    config::Config.Settings
end

"""
    finance_calendar(ctx::CalendarContext, category::CalendarCategory.T, start::Date, end_::Date; market=nothing, count=nothing, offset=nothing, next=nothing)

查询财务日历事件（财报 / 分红 / 拆股 / IPO / 宏观数据 / 休市等）。

# 参数
- `category`: 事件类型，见 [`CalendarCategory`](@ref)
- `start`, `end_`: 起止日期（含）；服务端可能返回晚于 `end_` 的事件，必要时请在客户端过滤
- `market`: 可选，按市场过滤（如 `"HK"`、`"US"`、`"CN"`）
- `count`: 每个日期最多返回的事件数；省略时使用服务端默认值
- `offset`: 在同一日期内跳过的事件数
- `next`: 分页方向，`CalendarPageDirection.Later` / `Earlier`

每个日期组的 `count` 是该日总数。若收到的事件数少于该值，将 `start` 和 `end_`
设为该日期，并将 `offset` 设为已收到的事件数以补取。`next_date` 会越过被截断的日期，
指向下一日期组，不能用来补取同一天的剩余事件。

# 端点
`GET /v1/quote/finance_calendar`
"""
function finance_calendar(
    ctx::CalendarContext,
    category::CalendarCategory.T,
    start::Date,
    end_::Date;
    market::Union{AbstractString,Nothing} = nothing,
    count::Union{Integer,Nothing} = nothing,
    offset::Union{Integer,Nothing} = nothing,
    next::Union{CalendarPageDirection.T,Nothing} = nothing,
)
    params = Dict{String,Any}(
        "date" => Dates.format(start, dateformat"yyyy-mm-dd"),
        "date_end" => Dates.format(end_, dateformat"yyyy-mm-dd"),
        "types[]" => _calendar_category_str(category),
    )
    isnothing(market) || (params["markets[]"] = String(market))
    isnothing(count) || (params["count"] = count)
    isnothing(offset) || (params["offset"] = offset)
    isnothing(next) || (params["next"] = next === CalendarPageDirection.Later ? "later" : "earlier")
    resp = ApiResponse(Client.http_get(ctx.config, "/v1/quote/finance_calendar"; params))
    resp.code == 0 ||
        @lperror(resp.code, resp.message, get(resp.headers, "x-request-id", nothing))
    construct(CalendarEventsResponse, resp.data)
end

end # module Calendar
