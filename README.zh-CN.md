[English](./README.md) | [中文](./README.zh-CN.md)

# Julia SDK for LongBridge API
非官方，目前仅自用，交易（Trade）模块某些函数暂未测试，欢迎提issue

## 更新日志
详细更新说明请见 [NEWS.md](NEWS.md)。

当前版本：**v0.20.1** —— 同步上游 openapi v5.9.0。

### v0.20.1 更新要点

- 修复解码多标的查询、订阅和退订请求中的证券代码列表时触发的 `MethodError`。请求编码不变。

### v0.20.0 更新要点

- 新增 `OutsideRTH.PreMarketAndOvernight`，主单和附加单均支持期权盘前及夜盘交易。今日与历史订单表新增 `Outside RTH` 列。
- 使用长桥香港应用签发的模拟交易凭证调用 `signals` 或 `signal` 时，SDK 也会在本地拒绝请求。

参考文档：

1. [官方文档](https://open.longbridge.com/docs)

2. [OpenAPI SDK Base](https://github.com/longbridge/openapi)

## 快速开始

### 安装

```julia
using Pkg
Pkg.add(url="https://github.com/rzhli/LongBridge.jl")
```

### 认证

LongBridge 支持两种认证方式：

#### 1. OAuth 2.0（推荐）

OAuth 2.0 使用 Bearer Token，无需 HMAC 签名。Token 自动持久化到本地并自动刷新。

**第一步：注册 OAuth 客户端**

```bash
curl -X POST https://openapi.longbridgeapp.com/oauth2/register \
  -H "Content-Type: application/json" \
  -d '{
    "client_name": "My Application",
    "redirect_uris": ["http://localhost:60355/callback"],
    "grant_types": ["authorization_code", "refresh_token"]
  }'
```

**第二步：构建 OAuth 句柄并创建配置**

```julia
using LongBridge

oauth = OAuthBuilder("your-client-id") |> build(url -> run(`xdg-open $url`))
cfg = Config.from_oauth(oauth)
```

首次运行时会打开浏览器进行授权，后续运行自动使用缓存的 Token。

浏览器授权使用 PKCE（S256），支持动态注册的 public 客户端。授权码交换的连接
超时为 10 秒，总超时为 35 秒；刷新和撤销请求的总超时为 30 秒。Token 请求
不跟随重定向，也不自动重试。

完整解除 OAuth 授权时，依次调用：

```julia
revoke!(oauth)  # 在服务器撤销令牌，保留本地副本。
clear!(oauth)   # 先删除缓存文件，再清空内存中的令牌。
```

`revoke!` 优先撤销 refresh token，没有时撤销 access token。`clear!` 仅清理本地；
缓存文件不存在不算错误，删除失败则保留内存令牌。这些操作与刷新共用同一把锁。
缓存路径仍为 `$LONGBRIDGE_TOKEN_DIR/<client_id>`（设置该环境变量时），否则为
`~/.longbridge/tokens/<client_id>`。已有 Context 持有同一个 OAuth 句柄；
需要停止其后台任务和 WebSocket 连接时，调用 `close(ctx)`。

本地回调服务只处理带有本次授权 `state` 的重定向。其他请求（包括报告错误的
重定向）只会得到错误页面并被忽略，流程继续等待，最长 5 分钟。服务端报告错误时，
异常和回调页面都会带上 `error_description`，例如 client ID 填错或仍是占位符时的
`OAuth authorization failed: internal_server_error: validate client err:oauth client not found`。
这段文本中的控制字符和不可见字符会被替换为空格，每个字段最多保留 512 个字符，
页面显示时做 HTML 转义。

OAuth 失败（包括 API 请求无法取得令牌）现在抛出 `OAuthError`，替代原来的
`LongBridgeError(401, ...)` 或底层 HTTP 异常。使用 `.code` 和 `OAuthErrorCode`
判断原因，无需解析错误文本；`.cause` 保留底层网络或文件操作异常。例如：

```julia
try
    revoke!(oauth)
    clear!(oauth)
catch err
    if err isa OAuthError
        @warn "OAuth 操作失败" code=err.code exception=err
    else
        rethrow()
    end
end
```

| 错误码 | `OAuthErrorCode` |
| --- | --- |
| 0 | `Other` |
| 1 / 2 | `NoTokenAvailable` / `NoRefreshToken` |
| 3 / 4 | `RefreshTokenFailed` / `RevokeFailed` |
| 5 / 6 / 7 | `AuthorizationFailed` / `AuthorizationTimeout` / `ExchangeCodeFailed` |
| 8 / 9 / 10 / 11 | `CsrfTokenMismatch` / `BindCallbackFailed` / `LocalAddressFailed` / `CallbackChannelClosed` |
| 12 | `NoHomeDir` |
| 13 / 14 / 15 / 16 | `TokenFileRead` / `TokenFileParse` / `TokenFileWrite` / `TokenFileDelete` |
| 17 / 18 | `CreateDirFailed` / `SerializeToken` |

错误码与上游 v5.5.0 一致，例如 `err.code == Int(OAuthErrorCode.RevokeFailed)`。
`CsrfTokenMismatch`（8）仅为兼容而保留，不再抛出：`state` 不匹配的回调会被忽略，
始终没有合法重定向时流程以 `AuthorizationTimeout`（6）结束。
读取缓存失败仍会记录日志并忽略，以便 `build` 重新发起授权。

#### 2. API Key（传统方式）

创建 `config.toml` 文件：

```toml
# 必填项
app_key = "your_app_key"
app_secret = "your_app_secret"
access_token = "your_access_token"
token_expire_time = "2025-07-22T00:00:00"  # ISO8601格式，UTC时间

# 可选项（不填使用默认值，默认为中国大陆节点）
# http_url = "https://openapi.longbridge.com"
# quote_ws_url = "wss://openapi-quote.longbridge.com/v2"
# trade_ws_url = "wss://openapi-trade.longbridge.com/v2"
# enable_papertrading = false
# quote_transport = "http"  # 可选；默认 "ws"，也可由 LONGBRIDGE_QUOTE_TRANSPORT 指定
# enable_overnight = false  # 可选；本 Julia SDK 默认 true
```

```julia
using LongBridge

cfg = Config.from_toml()
```

`us_` 前缀的凭证会自动使用美国数据中心。如需路由到模拟交易账户，可在 TOML
中设置 `enable_papertrading = true`，或在创建 Context 前调用
`enable_papertrading!(cfg)`。`us_company_overview`、`us_crypto_overview`、
`us_query_orders`、`us_asset_overview` 等美区专属接口会拒绝非美区凭证，
并返回明确错误。

### TLS 证书

SDK 不内置证书根。REST、OAuth 和 WebSocket 连接都按 `NetworkOptions.ca_roots_path()`
校验：Linux / BSD 上是操作系统的证书库，macOS / Windows 上是 Julia 自带的根证书
（不读取系统钥匙串 / 证书存储）。处于做 TLS 解密的公司代理之后时：Linux 上把代理的
根 CA 装进系统证书库即可；macOS / Windows 上需在启动 Julia 前把 `SSL_CERT_FILE`
（或 `JULIA_SSL_CA_ROOTS_PATH`）指向包含该根 CA 的 PEM 文件。该变量是替换根证书集合，
而不是追加。

### 行情

在 TOML 中设置 `quote_transport = "http"`，或使用
`Config.from_oauth(oauth; quote_transport=QuoteTransport.Http, enable_overnight=false)`，
即可通过 HTTP 拉取而不建立 WebSocket。若只想使用 HTTP，请不要调用 `member_id`、
`quote_level` 等账户行情信息查询：这些查询和订阅会按需连接 WS。
`realtime_*` 仍读取推送缓存，不会读取 HTTP 快照。

```julia
using LongBridge

cfg = Config.from_toml()

# 创建 QuoteContext（仅默认 WS 传输会立即启动连接）
ctx = QuoteContext(cfg)

# 获取标的基础信息
resp = static_info(ctx, ["700.HK", "AAPL.US", "TSLA.US"])

# 获取标的实时行情
quotes = quote_snapshot(ctx, ["GOOGL.US", "AAPL.US", "TSLA.US"])

# 获取期权实时行情
resp = option_quote(ctx, ["AAPL230317P160000.US"])

# 获取轮证实时行情
resp = warrant_quote(ctx, ["14993.HK", "66642.HK"])

# 获取标的盘口
resp = depth(ctx, "700.HK")

# 获取K线数据
candlesticks_data = candlesticks(ctx, "GOOGL.US", CandlePeriod.SIXTY_MINUTE, 365)

# 获取标的成交明细
trades_data = trades(ctx, "AAPL.US", 10)

# 获取标的当日分时
intraday_data = intraday(ctx, "700.HK")

# 获取标的历史 K 线
using Dates
history_data = history_candlesticks_by_date(
    ctx, "700.HK", CandlePeriod.DAY, AdjustType.NO_ADJUST; start_date=Date(2023, 1, 1), end_date=Date(2023, 2, 1)
)

# K 线 timestamp 使用 UTC 语义的 DateTime；如需保留原始 Unix 秒数：
history_data = history_candlesticks_by_date(
    ctx, "COHR.US", CandlePeriod.ONE_MINUTE, AdjustType.NO_ADJUST;
    start_date=Date(2026, 6, 17), end_date=Date(2026, 6, 18),
    include_timestamp_unix=true,
)

# 可选的带时区展示（需要安装一次 TimeZones.jl）：
# using Pkg; Pkg.add("TimeZones")
# using TimeZones
# to_market_time(history_data.timestamp[1], "America/New_York")

# 获取标的的期权链到期日列表
expiry_dates = option_chain_expiry_date_list(ctx, "AAPL.US")

# 获取市场交易日
trading_days_df = trading_days(ctx, Market.HK, Date(2025, 8, 1), Date(2025, 8, 30))

# 获取标的当日资金流向
capital_flow_data = capital_flow(ctx, "700.HK")

# 获取市场温度
temp = market_temperature(ctx, Market.US)

# 获取历史市场温度
history_temp = history_market_temperature(ctx, Market.US, Date(2025, 7, 1), Date(2025, 7, 31))

# 断开连接
disconnect!(ctx)
```

也可以使用 `close(ctx)`。Context 被回收时会尝试自动停止后台任务，
但需要确定性释放连接时仍建议显式调用 `close` 或 `disconnect!`。

### 交易

```julia
using LongBridge, Dates

cfg = Config.from_toml()

# 创建并连接 TradeContext
ctx = TradeContext(cfg)

# 获取账户资金
resp = account_balance(ctx)

# 获取持仓（可按 symbol 过滤）
resp = stock_positions(ctx)
resp = stock_positions(ctx; symbol = "700.HK")  # 写成 "00700.HK" 也可以

# 获取风险测评（适当性问卷）结果
assessment = risk_assessment(ctx)
assessment.risk                              # 例如 "A5"
get(assessment.approvals, "risk_audit", "")  # 例如 "pass"；值是字符串

# 获取今日订单
resp = today_orders(ctx)

# 获取历史订单（日期通过关键字参数传入；自动取回全部分页）
resp = history_orders(ctx; start_at = Date(2024, 1, 1), end_at = Date(2024, 2, 1))

# 获取今日成交
resp = today_executions(ctx)

# 获取历史成交
resp = history_executions(ctx; start_at = Date(2024, 1, 1), end_at = Date(2024, 2, 1))

# 下单（通过 SubmitOrderOptions 提交）
resp = submit_order(
    ctx, SubmitOrderOptions(
        symbol = "700.HK",
        order_type = OrderType.LO,
        side = OrderSide.Buy,
        submitted_quantity = 100,
        time_in_force = TimeInForceType.Day,
        submitted_price = 300.0,
    )
)

# 修改订单
resp = replace_order(
    ctx, ReplaceOrderOptions(
        order_id = "709043056541253632",
        submitted_quantity = 100,
        submitted_price = 301.0,
    )
)

# 撤单
resp = cancel_order(ctx, "709043056541253632")

# 断开连接
disconnect!(ctx)
```

交易 / 资产接口接受 App 显示的补零港股代码：`00700.HK` 按 `700.HK` 发送，其他市场
（包括 `000001.SZ`）原样发送。`history_orders` 按接口每页 1000 条的上限逐页请求，
直到服务端表示没有更多数据，每页一次请求；不传日期时服务端默认取最近 90 天。

`RiskAssessment` 逐字段对应服务端响应，不做任何解释：风险等级的刻度和专业投资者
代码 `pi` 没有文档，`pi_end_at` 和 `deadlines` 是单位未说明的原始整数，`approvals`
的值是字符串（`"true"` / `"false"`，不是布尔值）。遇到意外的编码时解码为 `0`、`""`
或空集合，而不是让调用失败。

### 美区资产与区域限制

AP / US 指凭证的数据中心。AP 账户交易美股时仍使用 AP 接口；US 账户使用下表中的替代方法。

| AP 专属查询 | US 账户替代方法 |
| --- | --- |
| `account_balance` | `us_cash_and_buy_power` / `us_asset_overview` |
| `cash_flow` | `us_transaction_history` |
| `stock_positions` | `us_asset_overview(...).stock_list` |
| `fund_positions(::TradeContext)` | 无对应接口 |
| `margin_ratio` | 无证券级对应接口；账户保证金见 `us_cash_and_buy_power(...).margin_status` |
| `all_executions` | `history_executions` |
| `order_detail` | `us_order_detail` |
| `exchange_rate(::PortfolioContext)` | `us_exchange_rates(::TradeContext)` |

以下为只读查询示例，`us_ctx` 使用 US 凭证创建：

```julia
using LongBridge, Dates

us_ctx = TradeContext(us_cfg)
cash = us_cash_and_buy_power(us_ctx; currency="USD")
holding = us_available_holding(us_ctx, GetUSAvailableHoldingOptions(
    symbol="BTCUSD.BKKT", equity_type="CRYPTO", position_side="LONG"))
page = us_transaction_history(us_ctx, GetUSTransactionHistoryOptions(
    start_at=DateTime(2026, 10, 1), end_at=DateTime(2026, 10, 24),
    page=1, size=20, types=["TT_CRYPTO_TRADING"], currency="USD"))
rates = us_exchange_rates(us_ctx).exchanges
close(us_ctx)
```

金额和持仓数量以字符串保留服务端精度；`available_qty` 对空头可以为负。
`equity_type` / `position_side` 的空字符串使用 `STOCK` / `LONG`；流水 `page` / `size` 非正数使用 1 / 20，空过滤条件不发送。
`length(page.items)` 小于请求页大小时已到末页。流水时间为 UTC，非法或缺失时间返回 `nothing`。
汇率按 `universal_key` / `spec_key` 排序并保留两层键；数字汇率转换为字符串，缺失值为 `""`。

### 时间条件单

构造选项不会下单。下面的写操作均已注释；使用前请确认账户、价格、数量与交易时段，
并在提交前重新计算将来的 UTC 时间。

```julia
using LongBridge, Dates

options = SubmitOrderOptions(
    symbol = "700.HK", order_type = OrderType.LO, side = OrderSide.Buy,
    submitted_quantity = 100, time_in_force = TimeInForceType.Day,
    submitted_price = 300.0, delayed_until = now(Dates.UTC) + Hour(1),
)
# submitted = submit_order(trade_ctx, options)

# 调整时间；请填入真实订单 ID 和该订单的实际数量：
# replace_order(trade_ctx, ReplaceOrderOptions(
#     order_id = "<order-id>", submitted_quantity = 100,
#     delayed_until = now(Dates.UTC) + Hour(2),
# ))
# 或清除时间条件（不是撤单，可能立即提交，请勿与上例连续执行）：
# replace_order(trade_ctx, ReplaceOrderOptions(
#     order_id = "<order-id>", submitted_quantity = 100, clear_delayed_until = true,
# ))

# 使用已创建的 TradeContext 只读查询：
# pending = today_orders(trade_ctx; status = [OrderStatus.DelayedNotReported])
# pending[:, ["Order ID", "Status", "Delayed Until"]]  # UTC+8，未设置时为 nothing
# detail = order_detail(trade_ctx, "<order-id>")
# detail.delayed_until  # UTC+8；复用于 UTC 请求前先减去 Hour(8)
```

多腿订单需显式导入
`using LongBridge.TradeProtocol: SubmitMultiLegOrderOptions, SubmitMultiLegOrderLeg, MultiLegStrategy`，
再在 `SubmitMultiLegOrderOptions` 中传入 `delayed_until`。多腿时间条件单仅支持 `LO` / `MO`；
请选择有效且未到期的合约。所有时间条件均要求晚于当前时间且不超过 90 天，由服务端校验。

### 附加止盈/止损单

仅构造选项不会发送请求；以下写操作默认注释，使用前请核对账户、价格、数量、
订单 ID 与交易时段。盘口档位仅适用于 LIT，由服务端校验。

```julia
using LongBridge
using DecFP: Dec64

attached = SubmitAttachedParams(
    attached_order_type = AttachedOrderType.Bracket,
    profit_taker_price = Dec64("330"), stop_loss_price = Dec64("280"),
    activate_order_type = OrderType.LIT,
    profit_taker_depth_level = 2, stop_loss_depth_level = 5,
)
options = SubmitOrderOptions(
    symbol = "700.HK", order_type = OrderType.LO, side = OrderSide.Buy,
    submitted_quantity = 100, time_in_force = TimeInForceType.Day,
    submitted_price = 300.0, attached_params = attached,
)
# submit_order(trade_ctx, options)

replacement = ReplaceOrderOptions(
    order_id = "<order-id>", submitted_quantity = 100,
    attached_params = ReplaceAttachedParams(
        attached_order_type = AttachedOrderType.Bracket,
        activate_order_type = OrderType.LIT,
        profit_taker_depth_level = 3, stop_loss_depth_level = 5,
    ),
)
# replace_order(trade_ctx, replacement)
# detail = order_detail(trade_ctx, "<order-id>")
# detail.attached_orders  # Vector{AttachedOrderDetail}
# today_orders(trade_ctx)[!, "Attached Orders"]
```

修改已有附加单可设置 `profit_taker_id` / `stop_loss_id`（Int64）。
`cancel_all_attached=true` 会请求取消全部附加单；不传该字段不等于取消。
可选字段未设置时不发送，显式的零/false 会保留；`expire_time` 使用 Unix 秒。

期权主单的 `SubmitOrderOptions.outside_rth` 和附加单的 `activate_rth` 可选
`OutsideRTH.OptionPreMarket`（期权盘前）或 `OutsideRTH.PreMarketAndOvernight`
（`PRE_MARKET_AND_OVERNIGHT`，期权盘前及夜盘）。可通过 `today_orders(ctx)[!, "Outside RTH"]`、
`history_orders(ctx)[!, "Outside RTH"]` 或 `order_detail(ctx, id).outside_rth` 查看主单时段。
行情配置 `enable_overnight` 不影响订单的交易时段。

### 实时行情订阅

```julia
# 1. 定义回调函数
function on_quote_callback(symbol::String, event::PushQuote)
    println(symbol, event)
end

# 2. 设置回调
set_on_quote(ctx, on_quote_callback)

# 3. 订阅行情 (可选择不同类型: QUOTE, DEPTH, BROKERS, TRADE)
Quote.subscribe(ctx, ["GOOGL.US"], [SubType.DEPTH]; is_first_push=true)

# 4. 取消订阅
Quote.unsubscribe(ctx, ["GOOGL.US"], [SubType.QUOTE, SubType.DEPTH])
```

## API 概览

### 上下文管理
- `Config.from_toml()`: 从 `config.toml` 文件加载配置
- `Config.from_oauth(oauth_handle)`: 从 OAuth 句柄创建配置
- `OAuthBuilder(client_id) |> build(open_url_fn)`: 构建 OAuth 句柄，通过浏览器进行授权
- `revoke!(oauth)` / `clear!(oauth)`: 在服务器撤销令牌 / 清理本地令牌
- `QuoteContext(config)`: 创建行情上下文；HTTP 拉取无需连接 WS，HTTP 模式下的 WS 专属操作按需建立连接
- `TradeContext(config)`: 创建并连接 `TradeContext`
- `disconnect!(ctx)` / `close(ctx)`: 断开连接并停止 Context 的后台任务

### 行情拉取
- `static_info(ctx, symbols)`: 获取标的基础信息
- `quote_snapshot(ctx, symbols)`: 获取股票实时行情快照（一次性服务器查询）
- `realtime_quote(ctx, symbol_or_symbols)`: 从本地缓存读取最新推送的行情（需先 `subscribe`）
- `option_quote(ctx, symbols)`: 获取期权实时行情
- `warrant_quote(ctx, symbols)`: 获取轮证实时行情
- `depth(ctx, symbol)`: 获取标的盘口数据
- `brokers(ctx, symbol)`: 获取标的经纪队列
- `participants(ctx)`: 获取券商席位 ID 列表
- `trades(ctx, symbol, count)`: 获取标的成交明细
- `intraday(ctx, symbol)`: 获取标的当日分时数据
- `history_candlesticks_by_date(ctx, ...)`: 按日期获取历史 K 线
- `option_chain_expiry_date_list(ctx, symbol)`: 获取期权链到期日列表
- `warrant_issuers(ctx)`: 获取轮证发行商 ID 列表
- `warrant_list(ctx, ...)`: 获取轮证筛选列表
- `trading_session(ctx)`: 获取各市场当日交易时段
- `trading_days(ctx, market, start_date, end_date)`: 获取市场交易日
- `capital_flow(ctx, symbol)`: 获取标的当日资金流向
- `capital_distribution(ctx, symbol)`: 获取标的当日资金分布
- `candlesticks(ctx, symbol, period, count)`: 获取 K 线数据
- `history_candlesticks_by_offset(ctx, ...)`: 按偏移量获取历史 K 线
- `option_chain_info_by_date(ctx, symbol, expiry_date; standard_only=false)`: 获取指定到期日的期权链合约列表（返回 `Vector{OptionChainContract}`，按 `direction` 过滤）
- `subscriptions(ctx)`: 查询当前已订阅的标的
- `calc_indexes(ctx, symbols)`: 获取计算指标
- `market_temperature(ctx, market)`: 获取市场温度
- `history_market_temperature(ctx, market, start_date, end_date)`: 获取历史市场温度
- `security_list(ctx, market, category)`: 获取标的列表

### 实时行情订阅
- `set_on_quote(ctx, callback)`: 设置行情推送的回调函数
- `set_on_depth(ctx, callback)`: 设置盘口推送的回调函数
- `set_on_brokers(ctx, callback)`: 设置经纪队列推送的回调函数
- `set_on_trades(ctx, callback)`: 设置成交明细推送的回调函数
- `set_on_candlestick(ctx, callback)`: 设置 K 线推送的回调函数
- `subscribe(ctx, symbols, sub_types)`: 订阅行情
- `unsubscribe(ctx, symbols, sub_types)`: 取消订阅

### 实时数据访问（本地缓存）
- `realtime_depth(ctx, symbol)`: 获取已订阅标的的缓存盘口数据
- `realtime_brokers(ctx, symbol)`: 获取已订阅标的的缓存经纪队列
- `realtime_trades(ctx, symbol; count)`: 获取已订阅标的的缓存成交明细
- `realtime_candlesticks(ctx, symbol, period; count)`: 获取缓存的 K 线数据

### K 线订阅
- `subscribe_candlesticks(ctx, symbol, period; count)`: 订阅并获取初始 K 线数据
- `unsubscribe_candlesticks(ctx, symbol, period)`: 取消订阅并清除缓存

### 自选股管理
- `create_watchlist_group(ctx, name; securities)`: 创建自选股分组
- `watchlist(ctx)`: 查看自选股分组
- `delete_watchlist_group(ctx, group_id, with_securities)`: 删除自选股
- `update_watchlist_group(ctx, group_id; name, securities, mode)`: 更新自选股分组

### 交易

- `account_balance(ctx)`: 获取账户资金（仅 AP）
- `stock_positions(ctx; symbol)`: 获取持仓（仅 AP；symbol 可选过滤）
- `fund_positions(ctx)`: 获取基金持仓（仅 AP）
- `today_orders(ctx; symbol, status, side)`: 获取今日订单
- `history_orders(ctx; symbol, status, side, start_at, end_at)`: 获取历史订单（自动翻页，返回 `DataFrame`）
- `today_executions(ctx; symbol)`: 获取今日成交
- `history_executions(ctx; symbol, start_at, end_at)`: 获取全部历史成交（自动翻页，返回 `Vector{Execution}`）
- `all_executions(ctx; symbol, order_id, start_at, end_at, page)`: 获取所有成交（仅 AP；`AllExecutionsResponse`）
- `order_detail(ctx, order_id)`: 获取订单详情（仅 AP；含 `multi_leg`、可选的 `delayed_until` 及 `attached_orders`）
- `submit_order(ctx, ::SubmitOrderOptions)`: 下单；可选 `delayed_until` 指定自动提交时间，`attached_params` 配置附加单
- `submit_multileg(ctx, ::SubmitMultiLegOrderOptions)`: 提交多腿期权组合订单；时间条件仅支持 LO / MO
- `replace_order(ctx, ::ReplaceOrderOptions)`: 修改订单；用 `delayed_until` 调整时间，或 `clear_delayed_until=true` 清除时间条件；`attached_params` 修改附加单
- `cancel_order(ctx, order_id)`: 撤单
- `estimate_max_purchase_quantity(ctx, ::EstimateMaxPurchaseQuantityOptions)`: 预估最大购买数量
- `cash_flow(ctx; start_at, end_at)`: 获取资金流水（仅 AP）
- `margin_ratio(ctx, symbol)`: 获取保证金比例（仅 AP）
- `risk_assessment(ctx)`: 获取会员的风险测评结果（`RiskAssessment`）
- `set_on_order_changed(ctx, callback)`: 设置订单状态变化推送的回调函数
- `Trade.subscribe(ctx, topics::Vector{TopicType.T})`: 订阅交易推送（如 `[TopicType.Private]`）
- `Trade.unsubscribe(ctx, topics::Vector{TopicType.T})`: 取消订阅交易推送

### 美区资产（TradeContext）

以下方法需要 US 凭证；AP 对应方法与示例见[美区资产与区域限制](#美区资产与区域限制)。

- `us_asset_overview(ctx)`: 获取资产概览，含股票与加密资产持仓
- `us_cash_and_buy_power(ctx; currency)`: 获取购买力、各币种资金及账户保证金状态（`USCashAndBuyPower`）
- `us_available_holding(ctx, ::GetUSAvailableHoldingOptions)`: 获取可交易数量（`USAvailableHolding`）
- `us_transaction_history(ctx, ::GetUSTransactionHistoryOptions)`: 获取单页资金流水，时间为 UTC（`USTransactionHistory`）
- `us_exchange_rates(ctx)`: 获取汇率，保留两层映射键并按键排序（`USExchangeRates`）

### 基本面（FundamentalContext）
- `FundamentalContext(config)`: 创建上下文（HTTP-only，无需 disconnect）
- `financial_report(ctx, symbol; kind, period)`: 完整财报（利润表/资产负债表/现金流量表）
- `institution_rating(ctx, symbol)`: 分析师评级（latest + summary，并行 fan-out）
- `institution_rating_detail(ctx, symbol)`: 评级历史明细
- `dividend(ctx, symbol)` / `dividend_detail(ctx, symbol)`: 分红历史 / 详细分配方案
- `forecast_eps(ctx, symbol)`: 分析师 EPS 预测
- `consensus(ctx, symbol)`: 营收/利润/EPS 一致预期 vs 实际
- `valuation(ctx, symbol)` / `valuation_history(ctx, symbol)`: P/E/P/B/P/S/股息率
- `industry_valuation(ctx, symbol)`：同业估值对比
- `industry_valuation_dist(ctx, symbol)`：行业估值分布，已弃用，上游正在下线。
- `company(ctx, symbol)`: 公司概况
- `executive(ctx, symbol)`: 管理层与董事会
- `shareholder(ctx, symbol)`: 主要股东
- `fund_holder(ctx, symbol)`: 持有该证券的基金/ETF
- `corp_action(ctx, symbol)`: 公司行动（分红、拆股、回购）
- `invest_relation(ctx, symbol)`: 对外投资关系
- `operating(ctx, symbol)`: 经营报告与关键指标
- `buyback(ctx, symbol)`: 回购数据
- `ratings(ctx, symbol)`: 多维度评级

### 市场数据（MarketContext）
- `MarketContext(config)`: 创建上下文
- `market_status(ctx)`: 各市场开/收市状态；状态字段使用 `MarketTradeStatus`
- `broker_holding(ctx, symbol, period)`: 净买/净卖前十券商
- `broker_holding_detail(ctx, symbol)`: 全部券商持仓明细
- `broker_holding_daily(ctx, symbol, broker_id)`: 指定券商日度持仓
- `ah_premium(ctx, symbol, period, count)`: A/H 溢价 K 线
- `ah_premium_intraday(ctx, symbol)`: A/H 溢价分时
- `trade_stats(ctx, symbol)`: 买/卖/中性方向成交统计
- `anomaly(ctx, market)`: 市场异动
- `constituent(ctx, symbol)`: 指数成份股（symbol 传指数如 `"HSI.HK"`）

### 财务日历（CalendarContext）
- `CalendarContext(config)`: 创建上下文
- `finance_calendar(ctx, category, start, end_; market, count, offset, next)`: `count` 限制每个日期的返回条数，`offset` 跳过同日事件，`next` 为 `CalendarPageDirection.Later` / `Earlier`。
  - 当 `length(group.infos) < group.count` 时，将起止日期都设为 `Date(group.date)`，`offset` 设为已收到的条数，补取同日事件。`next_date` 会跳过截断日期；如需严格遵守 `end_`，请在客户端过滤超出范围的日期。
  - `CalendarCategory`: `Report` / `Dividend` / `Split` / `Ipo` / `MacroData` / `Closed` / `Meeting` / `Merge`

### 基金业务（FundContext，v0.11.0 新增）

创建 `fund_ctx = FundContext(cfg)`，全部 28 个方法均为同步 HTTP 调用。基金标识使用 `funds` / `fund_positions` 返回的完整 `counter_id`，例如 `"UT/FD/HK0000384492"`。

| 类别 | 方法 |
| --- | --- |
| 基金目录 | `hot_funds`、`funds`、`fund_filters`、`fund_detail` |
| 分析比较 | `fund_analysis`、`fund_analysis_detail`、`fund_trend`、`fund_performance_comparison` |
| 收益表现 | `fund_annual_returns`、`fund_quarterly_returns`、`fund_performance` |
| 净值与配置 | `fund_nav`、`fund_nav_history`、`fund_nav_range`、`fund_holdings`、`fund_stock_holdings` |
| 账户持仓 | `fund_positions`、`fund_position`、`fund_position_performance`、`fund_position_profits`、`fund_position_nav`、`fund_position_dividends` |
| 订单交易 | `fund_orders`、`fund_order`、`fund_transactions`、`fund_validate_order`、`fund_submit_order`、`fund_cancel_order` |

```julia
fund_ctx = FundContext(cfg)
catalog = funds(fund_ctx, GetFundsOptions())
if !isempty(catalog)
    counter_id = first(catalog).counter_id
    nav = fund_nav(fund_ctx, counter_id)  # Vector{FundNavValue}
    history = fund_nav_history(fund_ctx, counter_id, FundPageOptions(page=1, size=20))
end
positions = fund_positions(fund_ctx, FundPositionsOptions())  # FundPositions
orders = fund_orders(fund_ctx, GetFundOrdersOptions(page=1, size=20))
```

可选参数通过选项结构体传入，如上例所示。日期范围字段名使用 `end_`，请求时发送为 `end`。金额等数值字符串保留原始精度，时间戳和订单 ID 使用 `Int64`，动态 JSON 字段保留为解析后的对象或数组。`asset_allocation`、`FundTrend.contrast_performances`、`detail_values`、`FundOrderDetail.order` 均可能为 `nothing`。

新基金渠道的持仓项名为 `FundHoldingPosition`，持仓概览选项为 `FundPositionsOptions`，避免与原交易模块类型冲突。原 `fund_positions(::TradeContext; symbol=...)` 保留原端点及过滤条件，返回项仍为 `TradeProtocol.FundPosition`。申购参数示例：`SubmitFundOrderOptions(counter_id=..., action="buy", currency="USD", amount="100.00")`；撤单使用返回的数值订单 ID。`trade_test.jl` 中的下单示例默认注释。

### 组合分析（PortfolioContext）

- `PortfolioContext(config)`: 创建上下文
- `exchange_rate(ctx)`: 全部支持币种的汇率（仅 AP；US 账户使用 `us_exchange_rates(::TradeContext)`）
- `profit_analysis(ctx; start, end_)`: 账户总盈亏（summary + sublist 并行 fan-out）
- `profit_analysis_by_market(ctx; page, size, market, ...)`: 按市场分页盈亏
- `profit_analysis_detail(ctx, symbol; start, end_)`: 单只证券盈亏明细
- `profit_analysis_flows(ctx, symbol; page, size, derivative, ...)`: 单只证券交易流水

### 价格提醒（AlertContext）
- `AlertContext(config)`: 创建上下文
- `list_alerts(ctx)`: 查询全部提醒（按证券分组）
- `add_alert(ctx, symbol, condition, trigger_value, frequency)`: 新增提醒
  - `AlertCondition`: `PriceRise` / `PriceFall` / `PercentRise` / `PercentFall`
  - `AlertFrequency`: `Daily` / `EveryTime` / `Once`
- `update_alert(ctx, item::AlertItem)`: 更新提醒
- `delete_alerts(ctx, ids::Vector{String})`: 删除提醒

### 社区自选股（SharelistContext）
- `SharelistContext(config)`: 创建上下文
- `list_sharelists(ctx; count)`: 我自己 + 已订阅的自选股列表
- `popular_sharelists(ctx; count)`: 热门列表
- `sharelist_detail(ctx, id)`: 列表详情（含成份股）
- `create_sharelist(ctx, name; description)`: 新建列表
- `delete_sharelist(ctx, id)`: 删除列表
- `add_sharelist_securities(ctx, id, symbols)`: 加入证券
- `remove_sharelist_securities(ctx, id, symbols)`: 移除证券
- `sort_sharelist_securities(ctx, id, symbols)`: 重排证券

### 定投计划（DCAContext）
- `DCAContext(config)`: 创建上下文
- `list_dca(ctx; status, symbol)`: 全部定投计划，可按状态/标的过滤
- `create_dca(ctx, symbol, amount, frequency; day_of_week, day_of_month, allow_margin)`: 新建
  - `DCAFrequency`: `Daily` / `Weekly` / `Fortnightly` / `Monthly`
  - `DCAStatus`: `Active` / `Suspended` / `Finished`
- `update_dca(ctx, plan_id; amount, frequency, ...)`: 更新（只传想改的字段）
- `pause_dca(ctx, plan_id)` / `resume_dca(ctx, plan_id)` / `stop_dca(ctx, plan_id)`: 暂停/恢复/永久停止
- `dca_history(ctx, plan_id; page, limit)`: 计划执行历史
- `dca_stats(ctx; symbol)`: 总览统计
- `dca_check_support(ctx, symbols)`: 批量检查标的是否支持
- `dca_calc_date(ctx, symbol, frequency; day_of_week, day_of_month)`: 计算下次交易日
- `dca_set_reminder(ctx, hours)`: 设置执行前提醒小时数（`"1"`/`"6"`/`"12"`）

### 社区话题与资讯（ContentContext）
- `ContentContext(config)`: 创建上下文
- `news(ctx, symbol)`: 某证券的资讯列表
- `topics_by_symbol(ctx, symbol)`: 某证券下的话题
- `my_topics(ctx; page, size, topic_type)`: 我自己发布的话题
- `topic_detail(ctx, id)`: 话题详情
- `topic_replies(ctx, topic_id; page, size)`: 话题评论
- `create_topic(ctx, title, body; topic_type, tickers, hashtags)`: 发布新话题，返回 ID
- `create_topic_reply(ctx, topic_id, body; reply_to_id)`: 评论（plain text，提到的 symbol 自动识别）

### 期权成交量与自选置顶（QuoteContext）
- `option_volume(ctx, symbol)`: 实时期权认购/认沽成交量
- `option_volume_daily(ctx, symbol, timestamp, count)`: 历史日度期权统计
- `update_pinned(ctx, mode::PinnedMode.T, symbols)`: 自选股置顶/取消置顶

### 行情快照与账户信息（QuoteContext）
- `quote_snapshot(ctx, symbols)`: 一次性服务器行情查询
- `realtime_quote(ctx, symbol_or_symbols)`: 从本地缓存读取最新推送的行情（需先 `subscribe`），与 `realtime_depth/brokers/trades` 语义一致
- `filings(ctx, symbol)`: 公司公告列表（REST `/v1/quote/filings`），返回 `Vector{FilingItem}`
- `member_id(ctx)` / `quote_level(ctx)` / `quote_package_details(ctx)`: 连接后通过 `QueryUserQuoteProfile` 拉取的真实值
- `subscribe_limit(ctx)` / `history_candlestick_limit(ctx)`: `QueryUserQuoteProfile` 返回的账户限制；profile 尚未加载时返回 `nothing`

历史 K 线的 `timestamp` 是不带时区的 `DateTime`，但其语义为 UTC。可用
`utc_iso8601` 输出带 `Z` 的明确 UTC 字符串；或安装 TimeZones.jl 后调用
`to_market_time(timestamp, "America/New_York")` 转换为交易所本地时间。
设置 `include_timestamp_unix=true` 会增加原始 Unix 秒数列 `timestamp_unix`，默认列结构不变。

### 账户记录和结算单（AssetContext）
- `AssetContext(config)`: 创建上下文（HTTP-only，无需 disconnect）
- `statements(ctx, type::StatementType.T; page, page_size)`: 结算单分页列表（`type` 为 `Daily` / `Monthly`）
- `statement_download_url(ctx, file_key)`: 用 `file_key` 换取结算单下载链接
- `bank_cards(ctx)` / `edda_applications(ctx, card_id, currency)`：查询关联银行卡及 eDDA 申请；传入数字形式的 `BankCard.id`。绑定失败原因见 `BankCard.bind_fail_reason`。
- `stock_transfers_in(ctx, GetStockTransfersInOptions(...))` / `stock_transfers_out(ctx, GetStockTransfersOutOptions(...))`：查询转入、转出申请；两个列表使用不同的状态枚举。不指定状态或传 `Unknown` 时返回全部状态。两者均提供 `agree_at`、`refuse_at`、`cancel_at`。
- `reward_records(ctx, GetRewardRecordsOptions(...))`：奖励记录；不支持日期筛选，可逐页获取后自行过滤。
- `coupons(ctx, GetCouponsOptions(...))` / `coupon_orders(ctx, card_id, order_type)`：默认查询未过期优惠券；`expired=true` 查已过期。查询用券订单时，传入 32 位十六进制 `Coupon.card_id` 和 `CouponOrderType.Locked` / `Settled`。
- `deposits(ctx, GetDepositsOptions(...))` / `withdrawals(ctx, GetWithdrawalsOptions(...))`：查询出入金记录。`page` 从 1 开始，`size` 默认 20，入金与出金上限分别为 20 和 50；`has_more` 表示本页已满，不保证下一页有记录。
- `deposit_detail(ctx, id)` / `withdrawal_detail(ctx, id)`：查询单笔入金/出金详情（`DepositDetail` / `WithdrawalDetail`），包含面向客户的备注（`DepositDetail.remark`、`WithdrawalDetail.admin_remark` / `statement_remark`）、收付款银行、手续费及出金进度节点（`progress` / `sub_steps`）。空 ID 会在本地以 `INVALID_ARGUMENT_CODE`（`-400001`）报错；服务端返回空记录时以 `RECORD_NOT_FOUND_CODE`（`-404001`）报错。

这 11 个账户记录接口均为只读，仅支持 AP 账户。日期筛选参数和返回的 `DateTime` 均按 UTC 解释。
未识别的状态为 `Unknown`，原始数字代码可从对应的 `*_raw` 字段获取。

### 选股器（ScreenerContext）
- `ScreenerContext(config)`: 创建上下文（HTTP-only，无需 disconnect）
- `screener_recommend_strategies(ctx, market)`: 指定市场（如 `"US"` / `"HK"`）的推荐内置策略
- `screener_user_strategies(ctx, market)`: 指定市场已保存的策略列表
- `screener_strategy(ctx, id)`: 单个策略详情（id 走 path 参数）；响应中 `filter_` 前缀自动剥离
- `screener_search(ctx, market; strategy_id=nothing, conditions=ScreenerCondition[], show=String[], page=0, size=20)`:
  Mode A（给 `strategy_id`，内部先拉策略再 POST）或 Mode B（用 `ScreenerCondition` 类型化条件）。`DEFAULT_RETURNS` 始终包含；响应中 `items[].indicators[].key` 的 `filter_` 前缀自动剥离。
- `screener_indicators(ctx)`: 可用指标元数据；`filter_` 前缀剥离 + 由 `tech_indicators` 重组 `tech_values`

### 基本面（FundamentalContext）
- `business_segments(ctx, symbol)`: 最新业务及地区分部收入；含发行人的财报期间（`report_txt`、`fp_start`、`fp_end`）和服务端返回的同比 `yoy`
- `business_segments_history(ctx, symbol; report, cate)`: 历史业务 + 地区分部
- `institution_rating_views(ctx, symbol)`: 机构评级分布的历史时间序列
- `industry_rank(ctx, market, indicator, sort_type, limit)`: 行业排名
- `industry_peers(ctx, counter_or_symbol, market; industry_id)`: 行业同业链（递归节点）
- `financial_report_snapshot(ctx, symbol; report, fiscal_year, fiscal_period)`: 财报快照（vs 预期对比、关键比率）
- `shareholder_top(ctx, symbol)`: 主要股东排行（原始 JSON）
- `shareholder_detail(ctx, symbol, object_id)`: 指定股东对象的持仓明细（原始 JSON）
- `valuation_comparison(ctx, symbol, currency; comparison_symbols)`: 估值对比（PE/PB/PS 含历史曲线）
- `etf_asset_allocation(ctx, symbol)`: ETF 资产配置（holdings / regional / asset class / industry 分组）
- `macroeconomic_indicators(ctx; country, keyword, offset, limit)`: 宏观经济指标列表，可按 `MacroeconomicCountry` 和关键字模糊过滤
- `macroeconomic(ctx, id; start_date, end_date, offset, limit, sort)`: 指定宏观指标的历史数据，默认最新数据在前

### 市场数据（MarketContext）
- `top_movers(ctx, markets, sort, limit; date)`: 异动榜
- `rank_categories(ctx)`: 可用的排行榜分类（原始 JSON）
- `rank_list(ctx, key; need_article)`: 指定分类的排行榜列表

### 行情（QuoteContext）
- `short_positions(ctx, symbol; count=20)`：HK/US 做空持仓数据，条目类型为 `ShortPositionsItem`，时间戳使用 UTC 语义的 `DateTime`。
- `short_trades(ctx, symbol; count=20)`：HK/US 做空成交记录，按 `.HK` 后缀自动选择端点。

### 策略信号（SignalContext）
- `SignalContext(config)`: 创建上下文（HTTP-only，无需 disconnect）
- `signals(ctx, ::SignalsOptions)`: 按标的/策略/催化剂/时间过滤查询信号，`limit`/`offset` 分页
- `signal(ctx, signal_id)`: 单条信号，含 `json_data` 完整分析
- 渠道为 `lb`、`lb_hk`、渠道缺失或凭证无法解码时，这两个接口均在本地报 `SIGNALS_NOT_AVAILABLE_CODE`（`-403001`），不应重试。
- 渠道含 `papertrading` 时，仅应用 ID 为 `longbridge` 的凭证受此限制。两项比较都忽略首尾空白和 ASCII 大小写。`LongBridge.RequestPolicy.app_id(token)` 优先从 `sub` 的 JSON 字符串读取 `app_id`，再回退到顶层，跳过空白值。其他应用或没有应用 ID 的模拟交易凭证不受影响。
- `security_facts(ctx, ::SecurityFactsOptions)`: 某标的的催化剂事实事件（异常检测、因子读数、来源、文本摘要）

### 网格交易（GridContext）
- `GridContext(config)`: 创建上下文（HTTP-only，无需 disconnect）
- `grid_submit(ctx, ::SubmitGridOrderOptions)`: 提交网格订单
- `grid_replace(ctx, ::ReplaceGridOrderOptions)`: 修改网格订单
- `grid_list(ctx, GetGridOrdersOptions(; page, limit, market, status, symbol, sort_by, sort_order))`: 网格订单列表
- `grid_list_by_ids(ctx, ::GetGridOrdersByIdsOptions)`: 按 ID 查询网格订单
- `grid_detail(ctx, ::GetGridOrderDetailOptions)`: 网格订单详情
- `grid_trigger_history(ctx, ::GetGridTriggerHistoryOptions)`: 网格触发历史
- `grid_cancel` / `grid_suspend` / `grid_restart(ctx, order_id)`: 撤销 / 暂停 / 重启网格订单
- `grid_symbol_info(ctx, symbol)`: 网格标的信息

## 许可证

MIT License
