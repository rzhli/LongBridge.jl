# Release Notes

## v0.20.1 (2027-01-01)

- Fixes a `MethodError` when decoding the repeated `symbol` field in `MultiSecurityRequest`, `QuoteSubscribeRequest` and `QuoteUnsubscribeRequest`. Decoding preserves symbol order. Request encoding is unchanged.
- Adds round-trip tests for multiple symbols, both first-push settings, and selective and full unsubscription.

## v0.20.0 (2026-12-30)

Syncs `longbridge/openapi` v5.9.0 (`b7a52a79`), including #649 and #653.

- Adds `OutsideRTH.PreMarketAndOvernight` (`PRE_MARKET_AND_OVERNIGHT`, value `5`) for option pre-market and overnight trading. `OutsideRTH.OptionPreMarket` means option pre-market only; its value (`4`) and wire spelling (`OPTION_PRE_MARKET`) are unchanged. Unknown wire values still decode to `OutsideRTH.UnknownOutsideRth`.
- `submit_order` accepts the new mode in `outside_rth` and in `attached_params.activate_rth`. The attached setting also works with `replace_order`. `today_orders` and `history_orders` append an `Outside RTH` column of type `OutsideRTH.T`, preserving existing column positions. `order_detail` exposes the mode in `outside_rth`, and attached orders decode it in `activate_rth` and `force_only_rth`.
- `signals`, `signal` and direct requests to the same routes now also fail locally with `SIGNALS_NOT_AVAILABLE_CODE` (`-403001`) for channels containing `papertrading` when the app ID is `longbridge`. Both comparisons ignore surrounding whitespace and ASCII case. Paper-trading tokens from other apps or without an app ID, including API-key tokens, are unaffected. Existing rules for all other channels, undecodable tokens and `security_facts` are unchanged.
- `LongBridge.RequestPolicy.app_id(token)` reads the first non-blank string `app_id` from the JSON-encoded `sub` claim or the top-level payload. It trims whitespace and returns `nothing` if unavailable. It does not verify the token.

## v0.19.0 (2026-12-21)

Syncs `longbridge/openapi` v5.8.0 (`a6b5cec0`), including #650, and applies Julia 1.13 codebase optimizations (while preserving Julia 1.10 compatibility).

### Account details (upstream v5.8.0)

- Adds `deposit_detail(ctx::AssetContext, id)` (`GET /v1/account/deposits/{id}`) and `withdrawal_detail(ctx::AssetContext, id)` (`GET /v1/account/withdrawals/{id}`), along with new types `DepositDetail`, `WithdrawalDetail`, `WithdrawalProgressStep` and `WithdrawalProgressSubStep`. Both routes are AP-only (US credentials fail locally with `LongBridgeError` code 403).
- `DepositDetail.remark` keeps the trimmed reviewer note only when `client_to_see_remark` is true, the deposit is not credited (a missing or `null` `state_code` defaults to protobuf zero value `DepositState.Processing` / `0`), and the note is non-blank; staff-only notes are dropped during decoding so they are never stored or serialized. Receipt URLs (`vochers` / `vouchers`) are not modelled (only `voucher_count`), nor is `modify_template`.
- `WithdrawalDetail` exposes `admin_remark`, `statement_remark`, receiving bank info, fees (`fee`, `mmf_fee`) and progress steps (`items` → `progress`, `sub_items` → `sub_steps`), while omitting payee personal details (`name`, `bank_account_name`, `payee_address`) and payee-card change history (`records`, `to_be_changed_card`).
- Record IDs are percent-encoded as a single path segment (encoding every byte except ASCII letters, digits, `-` and `_`). Empty/whitespace IDs fail locally before sending any request with `INVALID_ARGUMENT_CODE` (`-400001`), and empty server records (`id` empty or `"0"`) fail with `RECORD_NOT_FOUND_CODE` (`-404001`).
- Account amount decoding now also strips thousands separators (e.g. `"1,000.00"`), matching upstream's lenient decimal parser.

### Julia 1.13 performance, concurrency and hygiene optimizations

- `Utils.to_dataframe` now extracts columns via field-specialized helpers with tight column element types (`Vector{T}` for non-nullable fields, `Vector{Union{Missing,T}}` for `Union{Nothing,T}` fields) and safe indexing for arbitrary `AbstractVector`s.
- Narrowed abstract option struct fields (`GetHistoryExecutionsOptions.page`, `GetAllExecutionsOptions.page`, `SubmitOrderOptions.outside_rth`) to concrete types and made `Cache.CacheItem` immutable.
- Replaced non-atomic counter-ID cache publication with `@atomic :acquire / :release` copy-on-write snapshots, switched hot `Cache` / `Client` locks to `@lock`, eliminated intermediate string allocations in `Client.sign` and `Utils.symbol_to_counter_id`, and avoided `try-catch` control flow in protocol parsers while propagating `InterruptException`.
- Deferred `Client.shutdown!` out of `QuoteContext` / `TradeContext` GC finalizers via `@async` so finalizers never trigger locks, logging, or task switches, and expanded `PrecompileTools` workload coverage.

## v0.18.0 (2026-12-07)

Syncs `longbridge/openapi` v5.7.0 (`617dfda1`), including #642–#646. Upstream v5.6.1 republished v5.6.0 without SDK behavior changes, so it needs no separate Julia update.

- `BankCard.bind_fail_reason` exposes the gateway's binding failure reason, or `""` when omitted. `StockTransferIn` now exposes `agree_at`, `refuse_at` and `cancel_at` as UTC `DateTime` or `nothing`. The old positional constructors still work. Both transfer lists send `state=-1` for an unset or `Unknown` filter, so they no longer silently return only submitted applications. An explicit `Submitted` still sends `0`.
- `signals` and `signal` are no longer available to Longbridge Hong Kong accounts. The SDK rejects them locally with `LongBridgeError` code `SIGNALS_NOT_AVAILABLE_CODE` (`-403001`). Channels `lb` and `lb_hk` (ASCII case-insensitive), tokens without a channel and undecodable tokens are treated as Hong Kong. This applies to direct REST requests to the same routes as well. Do not retry; `security_facts` is unaffected but is not a replacement.
- REST paths must start with `/` and resolve to the configured scheme, host, port and userinfo. Malformed URLs and paths raise `InvalidRequestPath` before the REST request is sent. The signal check uses both the supplied path and the parsed request URL.
- OAuth REST requests with a bare access token no longer send an empty `X-Api-Key` header. OAuth handles with a client ID and API-key authentication send the same headers as before.
- `industry_valuation_dist`, `IndustryValuationDist` and `ValuationDist` are deprecated because the upstream endpoint is being retired. The peer comparison API `industry_valuation` remains supported and is not a drop-in replacement for distribution data.
- Default HTTP and WebSocket endpoints now use `longbridge.com` / `longbridge.cn` (replacing `longportapp.com` / `longportapp.cn`).

## v0.17.0 (2026-11-28)

Syncs `longbridge/openapi` v5.6.0 (`4380399bd`).

### Account records

- Adds nine read-only `AssetContext` methods: `bank_cards`, `edda_applications`, `stock_transfers_in`, `stock_transfers_out`, `reward_records`, `coupons`, `coupon_orders`, `deposits` and `withdrawals`. US credentials are rejected locally with `LongBridgeError` code 403 before the account request. All except `coupon_orders` use the channel inferred from the session token, if it can be decoded. The existing statement methods are unchanged.
- eDDA accepts list and legacy single-object replies. `edda_applications` takes the numeric `BankCard.id`; `coupon_orders` takes the 32-character hex `Coupon.card_id`. Transfer direction determines which state enum its filter accepts. Rewards flatten the cash, card or prize detail and expose its kind; rewards have no server-side date filter.
- Coupons expose typed terms, expiry and trading sessions. `no_expiry` distinguishes a far-future marker from a missing date. `top_list` and `bottom_list` can repeat across pages. `fund_interest` terms are not modelled upstream or here.
- Deposits expose `voucher_count`, not the receipts, and omit the gateway's unreliable `total`. Deposits and withdrawals always send a size: 20 by default (including nonpositive inputs), capped at 20 and 50 respectively. `has_more` means a full page came back, not that another page is guaranteed to contain records.
- Account timestamps use UTC `DateTime`, accepting seconds, milliseconds or RFC 3339 strings. Placeholder dates before 2000 or in/after 2100 decode as `nothing`. Optional amounts use `Dec128`; unknown enum codes retain their raw value in the companion `*_raw` field. `CouponStockFragment.amounts` is an unordered Julia `Dict`.

### Other changes

- `CashInfo.redemption_cash` exposes redeemable cash per currency as `Float64`, defaulting to `0.0` for a missing, null or empty value. The old positional constructor still works.
- `BusinessSegments` adds `report_txt` (issuer-specific fiscal period label), `fp_start`, `fp_end`, `yoy` and `regionals`. Each `BusinessSegmentItem` adds `value`, `id` and `yoy`. Old positional constructors are retained and new fields default to empty values. `rpt_date` is not exposed because the gateway does not reliably agree with the history endpoint.
- `grid_submit`, `grid_list`, `grid_symbol_info` and `submit_multileg` trim zero padding from HK symbols on the wire, leaving caller-supplied options and other markets unchanged.
- `finance_calendar` documents per-date truncation and single-day `offset` pagination. `next_date` advances to another date and `end_` is not a hard cutoff.
- `funds` now interprets a string `GetFundsOptions.filter` as JSON text rather than sending a JSON-encoded string. Julia dictionaries and other already-structured filters are unchanged.

### Validation

- The full offline and loopback suite passes 4,290 assertions on Julia 1.13.4 with the dependency versions recorded in `Manifest.toml`. The checks use fixture credentials and do not contact live accounts.
- The bilingual READMEs cover the new account-record APIs and calendar pagination. The gitignored local `quote_test.jl` and `trade_test.jl` demonstrations are updated and verified with simulated responses, but are not part of the release.

## v0.16.0 (2026-11-21)

Syncs `longbridge/openapi` v5.5.0 (`4fddc667`), including #625–#628.

### New features

- Adds `risk_assessment(ctx::TradeContext)` and `RiskAssessment`: the member's risk assessment (suitability questionnaire) result from `GET /v1/members/me/risk-assessment` — risk level, score, professional-investor status and the approval state of each item. AP and US credentials both work. The type mirrors the server response field for field: `risk`, `pi`, `approvals`, `re_authentication`, `pi_end_at`, `deadlines`, `risk_assessment_at`, `score` and `strategy_risk_levels`.
- Nothing is interpreted or unit-converted. The risk scale and the PI codes are undocumented, so do not infer an ordering from them; `pi_end_at` and `deadlines` stay raw integers because their unit (seconds or milliseconds) is undocumented; `risk_assessment_at` stays the server's date string, and an empty value does not by itself mean "never assessed"; approval values are strings (`is_corporate_client` arrives as `"true"` / `"false"`), not booleans.
- Decoding is lenient, so a change in how the gateway encodes a value cannot fail the call. Integers accept JSON integers or integer strings (the gateway sends int64 as strings); null, booleans, floats, malformed strings and out-of-range values become `0`. String fields, approval values and strategy risk levels keep strings, turn null into `""` and render any other value as compact JSON text. A map or list field holding anything other than a JSON object / array becomes empty. A successful response without a `data` object is still an error.
- `pi` and `score` are `Int32`, `pi_end_at` is `Int64`, and the maps are `Dict{String,String}` / `Dict{String,Int64}`. Upstream's maps are key-ordered; a Julia `Dict` iterates in no particular order, so sort the keys when the order matters (`show` does).

### Fixes

- `history_orders` returns every page. The endpoint caps a response at 1000 records and reports the overflow in `has_more`, which the SDK dropped, so a window holding more than 1000 orders silently produced a truncated DataFrame with no way to tell. It now walks the 1-based `page` parameter until `has_more` is false, dedupes by order ID and stops at a page that adds nothing new, bounded to 1000 pages, exactly like `history_executions`. The return type and columns are unchanged. An absent `has_more` defaults to false; a present value that is not a boolean, including null, raises instead of truncating.
- Trade and asset calls accept the zero-padded HK symbols the Longbridge apps display: `00700.HK` is sent as `700.HK`. Previously `/v1/asset/stock?symbol=00700.HK` answered 200 with no positions, so a padded symbol looked like an empty account rather than a mistake. Covers `stock_positions`, `history_orders`, `today_orders`, `history_executions`, `today_executions`, `all_executions`, `cash_flow`, `margin_ratio`, `estimate_max_purchase_quantity` and `submit_order`. Symbols of every other market, A-share codes such as `000001.SZ` included, are sent unchanged, and an all-zero HK code is left alone. Option structs keep the caller's spelling; the symbol is canonicalized when the request is built.
- Quote `subscribe`, `unsubscribe`, `subscribe_candlesticks` and `unsubscribe_candlesticks` canonicalize HK symbols the same way. Upstream's subscription calls have always done so; this SDK sent the symbol as given, which this release would have left inconsistent with the trade calls. The symbols returned by `subscribe` and tracked for resubscription are the canonical ones, which is also how pushes and the local cache are keyed. The `realtime_*` cache readers still take the symbol as given, as upstream does.
- OAuth authorization errors redirected back by the server keep their `error_description`, e.g. `OAuth authorization failed: internal_server_error: validate client err:oauth client not found`, which makes an unknown or placeholder client ID easy to spot. This SDK already appended the description; it is now sanitized: control characters, line/paragraph separators, zero-width characters, bidirectional overrides and malformed UTF-8 become spaces (which also defuses an ANSI escape sequence), and `error` and `error_description` are each capped at 512 characters, with `…` appended when truncated. The browser callback page shows the same text.

### Security

- The OAuth callback checks `state` before anything else, error redirects included. Previously the error branch ran first, so any web page could end a pending authorization with an error text of its choosing by sending the browser to `http://localhost:<port>/callback?error=…`. A callback whose `state` is wrong, missing or unreadable is now answered with an error page and ignored, and the flow keeps waiting for the real redirect. One warning is logged per flow, however often such a request is repeated.
- The callback pages are HTML (`text/html; charset=utf-8`) and show the reason for a failed authorization; redirect-supplied text is HTML-escaped. v0.15.0 used a fixed error body. v0.4.0–v0.14.0 echoed the raw `error` value in a response without an explicit Content-Type, so its browser rendering depended on content sniffing.

### Migration

- `history_orders` issues one request per page instead of always one, so a wide window takes longer and consumes more of the rate limit. Narrow `start_at` / `end_at` if that matters; with neither set the server defaults to a 90-day window.
- The browser authorization flow no longer raises `OAuthErrorCode.CsrfTokenMismatch` (8). A redirect with a wrong or missing `state` leaves the flow waiting, so without a valid redirect it ends with `AuthorizationTimeout` (6) after 5 minutes. Code matching code 8 from `build` should handle code 6 instead; the enum member and its number are kept.
- An error redirect is only honored when it carries the pending authorization's `state`, as RFC 6749 requires of the server. A hand-written redirect such as `/callback?error=access_denied` without it is ignored.
- Quote `subscribe` reports canonical symbols: subscribing `00700.HK` returns, tracks and receives pushes for `700.HK`.

### Scope

- TLS trust (#628) needs no Julia change, and nothing is widened in this release. The SDK pins no roots of its own: HTTP.jl verifies against `NetworkOptions.ca_roots_path()` for REST, OAuth and WebSocket connections alike. On Linux and BSD that is the operating system's certificate bundle (the roots shipped with Julia are used only when no system bundle is found), so a CA installed in the OS store, such as a TLS-inspecting proxy's, was already trusted. On macOS and Windows the roots shipped with Julia are used and the system keychain / certificate store is not read; behind an inspecting proxy, point `SSL_CERT_FILE` (or `JULIA_SSL_CA_ROOTS_PATH`) at a PEM bundle that contains the proxy's root. That variable replaces the root set, it does not add to it.
- Upstream's internal change (the WebSocket TLS connector and the OAuth token HTTP client are each built once) has no counterpart: REST and OAuth token requests have shared one process-wide HTTP client since v0.9.3, and WebSocket handshakes reuse it.
- `ValuationMetricData` / `ValuationHistoryMetric` gain docstrings carrying upstream's clarification: `high` / `low` are the bounds of the fair-value band, not the period maximum / minimum.
- The C, C++, Java, Node.js and Python binding changes require no Julia changes. Both READMEs document the release. The gitignored local `quote_test.jl` and `trade_test.jl` include OAuth timeout handling and TLS notes; their examples demonstrate canonical subscription symbols, padded HK trade queries, risk assessment and a bounded order-history window.

### Validation

- Offline and loopback regressions cover risk-assessment decoding and both data centers, normalized symbols in trade requests and quote subscriptions, order pagination and duplicate/error/empty-page handling, and OAuth state validation, timeout, error descriptions and HTML escaping. Tests use temporary credentials and storage.
- On Julia 1.13.4, `julia --startup-file=no --compiled-modules=existing --compile=min --project=. -e 'using Test; @testset "LongBridge regression" begin include("test/runtests.jl") end'` passes all 4,117 assertions. Another 48 checks validate release metadata, exports, all 24 Julia code blocks in both READMEs and the syntax of the local query scripts and valuation example. `git diff --check` passes. Project and Manifest package versions are 0.16.0; dependency versions are unchanged.

## v0.15.0 (2026-11-09)

Syncs `longbridge/openapi` v5.4.0 (`63abe9a8`), including #615–#617, #620 and #622.

### OAuth lifecycle and authorization

- Adds `revoke!(oauth)` and `clear!(oauth)`. Revocation sends RFC 7009 `POST /oauth2/revoke`, preferring the refresh token and falling back to the access token; it leaves memory and disk untouched. An empty client ID fails locally. Clear deletes the cached file before clearing memory, tolerates a missing file, and retains the in-memory token if deletion fails. Call revoke then clear to disconnect completely; Context tasks/connections can be stopped with `close(ctx)`.
- Refresh, revoke and clear share the handle's token lock. Revocation holds it for the entire request, preventing a concurrent refresh from rotating the token mid-revocation. Direct `OAuth.refresh_token!` calls now acquire the lock too. Refreshed/authorized tokens are saved before publishing them in memory.
- Browser authorization uses a fresh cryptographically random RFC 7636 S256 challenge/verifier pair. The authorization URL carries the challenge; only the code exchange receives the verifier. Callback port 0 uses the actual assigned loopback port. Duplicate callbacks cannot block shutdown, and callback failures retain typed error codes.
- Refresh/revoke requests have a 30-second total deadline; authorization-code exchange has a 10-second connect timeout and 35-second total deadline. OAuth POSTs disable redirects and automatic retries while continuing to use the process-wide HTTP client. Legacy API-key token-refresh timeouts are unchanged.

### Errors and migration

- Adds `OAuthError <: Exception` with numeric `.code`, `.message` and the underlying `.cause`, plus `OAuthErrorCode` values matching upstream's stable 0–18 table. OAuth failures previously reported as `LongBridgeError(401, ...)` or raw HTTP exceptions must now be caught as `OAuthError`; this also applies when REST/WebSocket setup cannot obtain a token.
- Server rejection messages retain `Server returned error response: <error>[: <error_description>]`; transport errors retain their underlying cause. Invalid token responses use refresh/exchange error codes. Storage failures have their own codes and are no longer swallowed by refresh fallback.
- Existing Julia cache paths, persisted JSON schema and the one-hour proactive refresh window are retained. A still-valid access token remains usable after a failed proactive refresh; expired-token refresh failures propagate. Cached-token load failures remain logged and ignored. Missing token-response expiry defaults to one hour, and an omitted/null refresh token preserves the previous refresh token.
- Both READMEs document disconnect semantics, error-code mapping and exception migration. Rust `oauth2`/`reqwest` changes, FFI-specific breaking changes and optimized Node.js publishing require no native Julia dependency or build changes.

### Validation

- Adds offline and loopback regressions for lifecycle, cache failures, refresh rotation, PKCE exchange, callback errors, builder fallback, error propagation, redirect refusal, request deadlines and concurrent token operations. Tests use temporary credentials and storage, without live account requests.
- On Julia 1.13.3, `julia --startup-file=no --compiled-modules=existing --compile=min --project=. -e 'using Test; @testset "LongBridge regression" begin include("test/runtests.jl") end'` passes all 3,479 assertions (336 new OAuth checks). Another 72 checks validate release metadata, exports and all 24 Julia code blocks in both READMEs. `git diff --check` passes. Project and Manifest package versions are 0.15.0; dependency versions are unchanged.

## v0.14.0 (2026-10-24)

Syncs `longbridge/openapi` v5.3.0 (`c275573c`), including #612 and #613.

### Fixes

- `option_chain_info_by_date` now sends `POST /v1/quote/options/strikes` with a JSON body. The old GET endpoint returned `404000`; public arguments and `Vector{OptionChainContract}` are unchanged. Dates remain `yyyymmdd` and `standard_only=false` is omitted.
- Missing/null `Execution.side` becomes `OrderSide.UnknownSide`. The upstream US execution fixture also exposed fractional quantities and Unix-second timestamps: `quantity` and `price` now use `Dec64`, avoiding integer conversion failures and binary floating-point loss. Unix-second strings/numbers follow trade UTC+8 readback semantics; existing ISO DateTime payloads and JSON round trips retain their values.
- `USCryptoEntry` now retains quantity, market, name, prices, P&L, position side and all remaining upstream holding fields. Its public symbol remains a full Julia SDK symbol (`BTCUSD.BKKT`), accepting both legacy `counter_id` and `symbol` + `market` payloads. Existing keyword and five-argument constructors remain supported.

### US assets

- Adds `us_cash_and_buy_power`, `us_available_holding`, `us_transaction_history`, `us_exchange_rates`, two keyword option structs and nine response types. All four methods require US credentials and use the shared synchronous HTTP client.
- Holding queries default empty equity type/position side to `STOCK`/`LONG`. Available quantity can be negative for shorts. Transaction requests use UTC `DateTime` bounds as Unix seconds, default nonpositive page/size to 1/20 and omit empty type/currency filters. Each call returns one page; there is no total count.
- New transaction timestamps are UTC `DateTime` or `nothing`. Missing, null, zero, negative, malformed, boolean, floating-point or beyond-year-9999 timestamps become `nothing`. Page numbers accept JSON integers or integer strings. Amounts and quantities stay strings.
- Exchange-rate responses flatten `universal_exchanges.<key>.spec_exchanges.<key>.exchanges`, preserving both map keys and sorting by them. Rates accept numeric/string values; missing/null rates become empty strings. Already-flattened responses also round-trip.

### Region restrictions and migration

- AP-only: `account_balance`, `cash_flow`, `stock_positions`, `fund_positions(::TradeContext)`, `margin_ratio`, `all_executions`, `order_detail`, and `exchange_rate(::PortfolioContext)`. US credentials now receive a local `LongBridgeError(403, ...)` before the API request, with endpoint alternatives. Restrictions use credentials, not the market of the traded security, and apply only to these queries; order writes are unaffected.
- Region errors keep the existing message prefix and append a recovery hint, including existing US fundamentals/order APIs and AP quote/DCA restrictions. Exact message comparisons should use the prefix or the error code instead.
- Code relying on `Execution.quantity::Int64` / `price::Float64` must accommodate `Dec64`. The new US transaction timestamps are UTC; the trade execution Unix-second readback convention is UTC+8. Do not interchange these DateTimes without converting the timezone semantics.
- Both READMEs include the AP-to-US method mapping and read-only US asset examples. Python wheel packaging and other language binding changes require no native Julia changes.

### Validation

- Adds offline parsing and loopback HTTP regression tests for option chains, fractional executions and pagination, all four US asset APIs, crypto fields, null/default handling, timestamps, exchange-rate ordering and API-key/OAuth region restrictions. No live account requests are used.
- Validation on Julia 1.13.2: `julia --project=. --startup-file=no --compiled-modules=existing --compile=min -e 'using Test; @testset "LongBridge regression" begin include("test/runtests.jl") end'` passes all 3,143 assertions. Another 38 checks validate release metadata, API documentation and the syntax of all 20 Julia code blocks in both READMEs. `git diff --check` passes.
- The committed Manifest records the tested dependency set, including HTTP.jl 2.12.3 and JSON.jl 1.12.2; package compatibility bounds are unchanged.

## v0.13.0 (2026-10-16)

Syncs `longbridge/openapi` v5.2.2 (`b1e69746`), including attached-order depth levels (#607).

### New features

- Adds the previously missing prerequisite attached-order API: `AttachedOrderType.{Unknown,ProfitTaker,StopLoss,Bracket}`, `SubmitAttachedParams`, `ReplaceAttachedParams`, and `AttachedOrderDetail`. Submit/replace options accept optional `attached_params`; existing requests are unchanged when it is omitted.
- Both attached-parameter structs expose optional `profit_taker_depth_level` / `stop_loss_depth_level` as Int32. They select the bid/ask level for the take-profit / stop-loss limit order's submitted price when `activate_order_type` is LIT. Business restrictions remain server-validated, as upstream.
- Attached parameters include trigger/limit prices, time in force, Unix-second expiry and RTH settings. Replacement additionally supports attached/main IDs, cancellation, quantity and market price. Nested enums and decimals use upstream wire strings; IDs, depth levels and booleans stay JSON primitives. Unset fields are omitted, not serialized as null; explicit zero/false are preserved.
- `Order` / `OrderDetail` expose `attached_orders::Vector{AttachedOrderDetail}`; today/history order-list DataFrames append `Attached Orders`. Missing/null collections become empty vectors. Attached-order prices/quantities use Dec64 and timestamps follow existing trade UTC+8 readback semantics.
- `AttachedOrderDetail.limit_depth_level` accepts signed integers and trimmed integer strings within Int32 range. Missing, null, zero, malformed, boolean, floating-point and out-of-range values become `nothing` without failing the response.

### Compatibility and scope

- Keyword construction remains compatible. Positional `SubmitOrderOptions` / `ReplaceOrderOptions` constructors need a trailing `nothing`; `Order` / `OrderDetail` need a trailing `AttachedOrderDetail[]`. Direct typed JSON parsing of older orders retains a default empty attached-order vector.
- This native Julia SDK does not use the upstream C ABI. Header rebuild/zero-initialization requirements and the Node.js/Python glibc baseline / publishing fixes (#608–#609), plus Java publishing-plugin update (#606), require no Julia changes.
- Both READMEs document the latest release, migration notes and safe submit/replace/readback examples; write calls remain commented out. The gitignored local `trade_test.jl` also demonstrates attached-order submission, depth replacement, cancellation and readback; `quote_test.jl` needs no v5.2.2-specific change.

### Tests

- Adds `test/test_v5_2_2_sync.jl` covering exports, enum wire mappings, optional fields, decimal/ID serialization, Int32 boundaries, delayed-order coexistence and all three order-query endpoints. Tests use fake credentials and loopback HTTP only; no live authentication or trading calls are made.
- Validation: `julia --project=. --startup-file=no test/runtests.jl` passes all 2,219 assertions (including 463 new checks); 28 additional checks validate README syntax and execute the offline attached-order option examples. Another 23 offline checks validate both local interactive scripts, ensure write calls remain commented out, and capture the new trade examples' options with local stubs. `git diff --check` passes.

## v0.12.0 (2026-10-15)

Syncs `longbridge/openapi` v5.2.1 (`9940c786`), including #595 and #604.

### New features

- **Time-condition orders:** `SubmitOrderOptions` and `SubmitMultiLegOrderOptions` gain optional `delayed_until::DateTime` (UTC). The server holds the order in `DelayedNotReported` and submits it at that time. It must be later than now and at most 90 days ahead; multi-leg time conditions support only LO / MO. These restrictions are validated by the server, matching upstream.
- **Replace:** `ReplaceOrderOptions.delayed_until` moves the time; `clear_delayed_until=true` takes precedence and sends the wire sentinel `delayed_until=1`. Leaving both unset preserves the condition. Timestamps at or before Unix second 1 are clamped to 2 so an invalid past date cannot silently submit a regular order or clear a condition.
- **Order readback:** `Order` / `OrderDetail` gain `delayed_until`; order-list DataFrames append a `Delayed Until` column. Readback uses the existing trade timestamp convention (UTC+8 `DateTime`, unlike UTC request dates). Missing, null, zero, negative, malformed or out-of-range values become `nothing`; Unix seconds encoded as numbers or strings are accepted.
- **New order status:** `OrderStatus.DelayedNotReported = 18` is appended after `PartialWithdrawal = 17`; all previous values are unchanged, including order-changed push parsing.
- **Quote HTTP transport:** `QuoteTransport.WebSocket` (default) / `QuoteTransport.Http`, configured through `Settings`, `from_oauth`, TOML `quote_transport = "http"`, or `LONGBRIDGE_QUOTE_TRANSPORT=ws|http`. Explicit configuration overrides the environment. Invalid values raise `ArgumentError`.
- All 20 pull methods backed by 19 mapped quote commands can now use `POST /quote/*`, retaining their public return types. HTTP-only usage does not start a WebSocket. Subscriptions and account quote-profile queries start the WS worker on demand; realtime getters still read the local push cache. Existing HTTP-only quote APIs also avoid starting a socket in HTTP mode.
- HTTP decoding handles numeric strings, camelCase keys, absent/null fields, nested messages and unknown keys. With `enable_overnight=false`, US equity overnight quotes and intraday lines are removed; all-session K-line windows filter overnight bars and refill capped windows (at most 8 extra requests, at most 1000 bars each). Indices and non-US symbols are not filtered.

### Compatibility fixes

- `Config.from_toml` now reads `enable_overnight`, so `enable_overnight = false` takes effect with either quote transport.
- HTTP trade-type decoding uses the market-specific wire string, not Julia enum ordinals. Missing/null codes match the WebSocket's empty-string default; numeric US code `1` is read as `"1"` (`StoppedStock`). Numeric enums also accept the gateway's empty-string zero value.
- Proto-JSON decoding accepts boolean spellings and rejects malformed integer/string shapes instead of silently converting integral floats or objects into valid-looking data.

### Migration notes

- Existing keyword-based order options keep their defaults: no `delayed_until` means an ordinary order; replacement without either time-condition option preserves the current condition. Positional construction of `SubmitOrderOptions`, `SubmitMultiLegOrderOptions`, `ReplaceOrderOptions`, `Order`, or `OrderDetail` must account for the appended fields (use `nothing` / `false` when unset). Code matching the full order-status set should handle `DelayedNotReported`.
- Order-list DataFrames append a `Delayed Until` column. Do not feed its UTC+8 values directly back into a UTC request; subtract `Hour(8)` first if reusing a readback timestamp.
- The minimum HTTP.jl version is now 2.8 (still within major version 2); the committed Manifest records the tested dependency set.
- Updated the local interactive `quote_test.jl` / `trade_test.jl` examples with transport selection, lazy profile queries, delayed-order operations and explicit protocol-type imports. These files remain gitignored local examples; the published READMEs contain the configuration and time-condition usage examples.

### Caveats and tests

- The HTTP gateway may expose different business error codes or replica values than WS; overnight intraday data can be empty after filtering. HTTP uses the shared client's retry policy, not WS per-command rate limiting. A failed refill fails the call; hitting its round limit logs a warning and returns the available bars.
- Adds loopback tests covering all mapped quote endpoints, configuration (including invalid environment values and explicit overrides), delayed-order submission/replacement/readback/push status, lazy WS routing, DST boundaries, and bidirectional/date-range overnight refill. Includes HTTP/WS trade-type parity and delayed timestamp boundary/malformed-value regressions. No live account orders are submitted.
- Validation: `julia --project=. --startup-file=no test/runtests.jl` passes all 1,756 assertions; 44 offline checks validate the local interactive examples, and 28 checks validate README syntax, time-condition option construction and release metadata. No live authentication or trading calls were executed during these checks.
- This is a native Julia SDK, not a C/C++ binding. Upstream's header rebuild / zero-initialized C option-struct requirement does not apply here; the Go SDK ships separately as `openapi-go v0.29.1`.

## v0.11.0 (2026-10-01)

Sync with upstream `longbridge/openapi` **v5.2.0** (`b2f749a3`, released 2026-09-30).

### Breaking changes

- `fund_positions(::TradeContext)` now exposes `FundPosition.counter_id` instead of `symbol`. New responses contain the full ID, e.g. `UT/FD/HK0000384492`; recover the ISIN with `last(split(position.counter_id, '/'))`. The legacy JSON key `symbol` remains accepted, preserving its original value. The request-side `symbol` filter is unchanged.

### New features

- **`FundContext`** adds all 28 mutual-fund endpoints: catalog and filters, fund detail and analysis, returns and performance, NAV, holdings, account positions, dividends, orders, transactions, order validation/submission/cancellation. Uses the existing synchronous HTTP client and authentication configuration.
- Adds 39 response types and 14 keyword option structs. Numeric strings preserve backend precision, timestamps stay Unix seconds, and server-defined JSON fields remain decoded JSON values. Nullable nested objects accept `nothing`; `Int64` fields accept JSON numbers or numeric strings, including empty/unparseable strings as zero, matching upstream.
- Public fund methods use `fund_` prefixes (except `hot_funds` and `funds`). `fund_positions` dispatches on either `TradeContext` or `FundContext`. The new account-position item is `FundHoldingPosition` and its request type is `FundPositionsOptions`, avoiding the existing trade types.
- Full fund IDs are sent as `counter_id` query parameters. Latest NAV, performance and position performance send a single-element JSON array in `counter_ids`; order-list filters use repeated `counter_id` query parameters.
- **Calendar pagination:** `finance_calendar` gains optional `count`, `offset`, and `next::CalendarPageDirection.T` keywords (`Later` / `Earlier`). Defaults preserve the existing call signature. `next_date` is returned unchanged, with null/missing cursors normalized to the empty string.

### Examples and tests

- Updates `quote_test.jl` with calendar pagination, fund market data, and option contracts selected from returned expiry dates. Updates `trade_test.jl` with the fund identifier migration, fund position/order examples, and the typed grid-list options. Both files use top-level examples for running individual requests interactively. Fund order writes remain commented out.
- Adds loopback HTTP tests for all 28 fund endpoints, optional query/body serialization, response wrappers, nullable fields, number/string IDs, legacy holdings, and calendar pagination. No live orders are sent by these tests.
- Validation: all 1,323 assertions in `test/runtests.jl` pass; both interactive example files pass syntax checks without executing live requests.

### Documentation

- Both READMEs show only the latest release notes; historical changes remain in this file. API overviews describe current behavior without old version labels.
- Updates the reference links to `https://open.longbridge.com/docs` and `https://github.com/longbridge/openapi`, and corrects the documented `grid_list` option signature.

## v0.10.0 (2026-09-22)

Sync with upstream `longbridge-openapi` v4.2.1 → v5.1.0. Adds two new Contexts (Signal, Grid), multi-leg option orders, and moves the option chain onto an HTTP endpoint. Contains breaking changes.

### Breaking changes

- **Option chain moved to an HTTP endpoint (#588).** `option_chain_info_by_date(ctx, symbol, expiry_date)` is now backed by `GET /v1/gemini/option/option_chain_list` instead of quote socket command `21`. It returns `Vector{OptionChainContract}` (one entry per contract) instead of the strike-paired `StrikePriceInfo`. A strike listed on one side only now yields a single entry, so filter on `direction` (`OptionDirection.Call` / `Put`) instead of reading `call_symbol` / `put_symbol`. New `standard_only::Bool = false` keyword. New enums `OptionDirection`, `OptionExpiryCycleType`, `OptionStandardAttr`. The 30-minute client-side cache is gone. `option_chain_expiry_date_list` is unchanged (still socket command `20`).
- **`history_executions` now returns `Vector{Execution}` (#591)** instead of `ExecutionResponse`. It transparently pages through all `has_more` results (deduping by `trade_id`), so callers no longer see or handle pagination.
- **`Execution` gained a `side::OrderSide.T` field.** Positional constructors must supply it.
- **`valuation_comparison` (#581)** now sends `symbol` and `comparison_symbols` (repeated query array) directly instead of converting to counter-ids. The public signature is unchanged.

### New features

- **Multi-leg option orders (#575, #590).** `submit_multileg(ctx, ::SubmitMultiLegOrderOptions)` → `POST /v1/trade/order/multileg` submits a combination order (vertical spreads, straddles, strangles, collars, calendar spreads) whose legs are placed as a single strategy order. New `MultiLegStrategy` enum (including `CalendarCallSpread` / `CalendarPutSpread`), `MultiLegPosition`, `ContractDirection`, and the leg/info types `SubmitMultiLegOrderLeg` / `SubmitMultiLegOrderOptions` / `MultiLegOrderLeg` / `MultiLegInfo`. `Order` and `OrderDetail` now carry a `multi_leg::Union{MultiLegInfo,Nothing}` field, populated on `today_orders` / `history_orders` / `order_detail`.
- **`SignalContext` (#577, #578).** Strategy signals and catalyst facts: `signals(ctx, ::SignalsOptions)` (`GET /v1/signals`), `signal(ctx, id)` (`GET /v1/signals/{id}`), `security_facts(ctx, ::SecurityFactsOptions)` (`GET /v1/facts/security_facts`). New types `Signal`, `SignalsResponse`, `SecurityFact`, `Outlook`, `SignalStatus`, `FactType`, `FactDirection`, and the fact detail types; `nl_tags` parses the JSON-in-a-string NL fields.
- **`GridContext` (#570).** Grid trading: `grid_submit`, `grid_replace`, `grid_list`, `grid_list_by_ids`, `grid_detail`, `grid_trigger_history`, `grid_cancel`, `grid_suspend`, `grid_restart`, `grid_symbol_info`. Methods are `grid_`-prefixed to avoid Base/namespace collisions. New `GridTradeRule`, `GridOrder`, `GridOrderDetail`, `GridSymbolInfo`, and the `TriggerPriceType` / `GridTimeInForce` / `GridLimitEvent` enums.
- **`all_executions` re-enabled (#4f988fe).** `all_executions(ctx; ...)` → `GET /v3/trade/execution/all` returns `AllExecutionsResponse`. `Execution` in its `trades` carries the new `side` field.

### Not ported

- `public_agents` (AI agents, #565) — deliberately skipped.
- `submit_strategy_questionnaire` — removed upstream in #585, never existed here.

### Tests

- Added `test/test_v0_10_0_sync.jl` covering exports, option-chain contract parsing, multi-leg strategy + `multi_leg` readback, signal/fact parsing, and grid rule serialization.

## v0.9.6 (2026-09-05)

### HTTP client (HTTP.jl 2.x)

- The shared `HTTP.Client` now has an overall `request_timeout` (60 s) in addition to the phased connect/read-idle/write-idle timeouts. Previously a server that trickled bytes could hold a Context worker task indefinitely, because only the idle windows were bounded. HTTP.jl applies this deadline across retries and backoff sleeps, so it is set above the upstream Rust SDK's 30 s per-attempt timeout.
- Requests send `User-Agent: openapi-sdk LongBridge.jl/<version>` instead of HTTP.jl's default `HTTP.jl/<version>`, keeping the upstream `openapi-sdk` identifier the Rust SDK uses.
- `429 Too Many Requests` is now retried for every method, matching the upstream SDK: the gateway rejects rate-limited requests without executing them, so resending has no side effect. HTTP.jl's built-in policy only retried 429 for idempotent methods, which made a throttled `submit_order` fail immediately. Everything else still defers to the built-in policy, so non-idempotent requests are never resent after a transport error.
- REST requests go through a single `HTTP.request(method, url; ...)` call instead of four per-verb branches, headers are built directly as HTTP.jl's canonical `Vector{Pair{String,String}}`, and `Client.sign` takes the timestamp explicitly instead of reading it back out of a header dictionary. The signed query string is still passed inline in the URL so it reaches the wire byte-for-byte.
- WebSocket handshakes reuse the shared client (`WebSockets.open(...; client = HTTP_CLIENT)`), so quote/trade connections share its transport, DNS cache, and TLS configuration and inherit its disabled cookie jar. Passing the client explicitly keeps HTTP.jl from closing it when a socket closes, and the client's REST timeouts do not apply to the established long-lived connection.
- OAuth and token-refresh calls share one `TOKEN_REQUEST_KW` configuration instead of repeating the client and four timeout keywords at each call site, and token exchanges let HTTP.jl form-encode their `NamedTuple` bodies (which also sets `Content-Type`) rather than calling `escapeuri` by hand. Timeout values are unchanged.
- `ApiResponse` header lookups (`x-request-id`, `x-trace-id`) are a single dictionary lookup instead of a linear scan that lowercased every key.

### Security

- The OAuth callback server binds to `127.0.0.1` instead of `0.0.0.0`. The callback carries the authorization code and CSRF state, and the redirect URI is always `http://localhost:<port>/callback`, so the endpoint no longer needs to be reachable from the local network. Callers that previously reached the callback from another host should forward the port to loopback.

### Tests

- Added `test/test_http_client.jl`: shared-client configuration, the retry policy, signature stability, case-insensitive header lookup, the REST wire format over a loopback server (including signatures identical to the previous implementation, `DELETE` with a body, and the 429 retry), and a WebSocket handshake through the shared client.

## v0.9.5 (2026-09-05)

### JSON3.jl → JSON.jl 1.0 migration

- Replaced the `JSON3` and `StructTypes` dependencies with `JSON` (1.0+, which brings `StructUtils`). Reading is now `JSON.parse` / `JSON.parse(json, T)`, writing is `JSON.json`.
- The hand-written response constructors are no longer `StructTypes.CustomStruct` + `StructTypes.construct` overloads. They are methods of `LongBridge.Utils.construct(T, obj::Utils.JSONObject)`, a package-owned generic function (also reachable as `LongBridge.construct`, unexported); protocol modules extend it with `import ..Utils: construct`. Call sites that used `StructTypes.construct(T, resp.data)` now use `construct(T, resp.data)`.
- `Utils.JSONObject` is the new alias for the decoded-object type (`JSON.Object{String,Any}`, previously `JSON3.Object`). It keeps symbol-key access (`obj.field`, `obj[:field]`, `get(obj, :field, default)`), so the constructors are unchanged apart from the type annotation. JSON arrays are plain `Vector{Any}` now instead of `JSON3.Array`.
- Types that were declared `StructTypes.Struct()` for typed parsing need no declaration at all: JSON.jl detects plain structs. The US-region models switched from `Base.@kwdef` + `StructTypes.Mutable()` to StructUtils' `@kwarg`, so their field defaults are visible to the parser, and `StructTypes.names` renames became field tags (`&(json = (name = "counter_id",),)`).
- The custom `"Gtc"`/`"GTC"` → `OrderTag.LongTerm` and `"OPTION_PRE_MARKET"` → `OutsideRTH.OptionPreMarket` wire mappings are now `JSON.lift` methods; all other enums keep matching by member name.
- Renamed `Utils.json3_to_mutable` to `Utils.json_to_mutable` (same recursive `JSON.Object`/array → `Dict{String,Any}`/`Vector{Any}` conversion).
- Added `test/test_json_migration.jl`, which pins the untyped-parsing contract, the enum wire values, and the typed parsing of orders, executions, order details, push events, and positions.

## v0.9.4 (2026-08-22)

### Documentation

- Documented the outer/inner handle design on `QuoteContext`/`TradeContext` and their internal `InnerQuoteContext`/`InnerTradeContext` worker types. Each public handle owns a single `inner` reference to the mutable worker state; the background tasks retain only `inner`, never the outer handle, so the handle stays collectable and dropping it can run the finalizer that signals the loops to stop. The handle is a `mutable struct` because Julia requires a mutable object to attach a finalizer — users do not mutate it, and `inner` is private. No behavior changed.

## v0.9.3 (2026-08-15)

### Reliability and resource lifecycle

- `QuoteContext` and `TradeContext` now share an explicit shutdown signal with their WebSocket clients. `disconnect!` and `close` are idempotent, close command/push channels, wake pending requests, stop reconnect work, and no longer wait indefinitely for a connection attempt before returning.
- Dropping a Context now triggers best-effort automatic cleanup. Quote push dispatch no longer retains the outer `QuoteContext`, allowing its finalizer to signal the background tasks to stop; explicit `close(ctx)` remains recommended for deterministic cleanup.
- WebSocket connection and message-loop tasks are tracked, reconnect backoff observes shutdown, and `WSClient.disconnect!` no longer returns before cancelling an active reconnect task when the socket is already absent.
- Full reconnect no longer interrupts its own task while closing the previous socket, and pending WebSocket requests are released when their client shuts down.

### HTTP client

- REST, OAuth, and legacy token-refresh requests now use one process-wide `HTTP.Client`, sharing its connection pool and transport state. OAuth token exchanges retain their previous 60-second request, 10-second response-header, and 30-second read-idle timeouts.
- The shared client disables cookie storage because OpenAPI authentication is applied explicitly per request.

## v0.9.2 (2026-07-25)

- Decodes and exposes the `subscribe_limit` and `history_candlestick_limit` values from `QueryUserQuoteProfile` via `QuoteContext` accessors.
- Documents historical candlestick timestamps as UTC-semantic `DateTime` values and adds opt-in `timestamp_unix` output plus `utc_iso8601` formatting.
- Adds an optional `TimeZones.jl` extension for explicit market-time conversion through `to_market_time` without changing existing UTC-compatible columns.
- Fixes OAuth data-center routing in `Config.dc_region` by correctly resolving the OAuth access token.

## v0.9.1 (2026-07-22)

### Upstream v4.4.1 synchronization ([release](https://github.com/longbridge/openapi/releases/tag/v4.4.1))

- Temporarily disables `all_executions` until the upstream API is available again; the request and response model types remain available for a future restoration.
- Preserves the HTTP status, `x-trace-id`, complete response headers, and raw body in `UnexpectedHttpResponse` when an intermediary returns a non-OpenAPI error response.

### HTTP error diagnostics

```julia
try
    response = today_executions(ctx)
catch err
    if err isa UnexpectedHttpResponse
        @error "unexpected upstream response" status=err.status trace_id=err.trace_id body=err.body
    end
    rethrow()
end
```

## v0.9.0 (2026-07-22)

### US data-center and paper-trading support

- Automatically detects `us_`-prefixed API-key or OAuth credentials and routes REST and WebSocket connections to the US data center; requests now include the `x-dc-region` header.
- Adds `enable_papertrading!(cfg)`, the `enable_papertrading` TOML/environment option, and `x-papertrading` routing for REST and WebSocket requests.
- US-only APIs validate the credential region locally and return a clear `LongBridgeError` instead of sending a request to the wrong data center.

### New US-region APIs

- Fundamental data: `us_company_overview`, `us_valuation_overview`, `us_financial_overview`, `us_financial_statement`, `us_key_financial_metrics`, `us_analyst_consensus`, `us_etf_dividend_info`, `us_company_dividends`, and `us_etf_files`.
- Quote data: `us_crypto_overview`, including `BTCUSD.BKKT` ↔ `VA/BKKT/BTCUSD` symbol conversion.
- Trading and assets: `us_query_orders`, `us_order_detail`, `us_asset_overview`, and `us_realized_pl`, with typed response models and normalized symbols.
- Adds `all_executions` for paginated `GET /v3/trade/execution/all` history.

### Trading model updates

- `SubmitOrderOptions` now accepts typed `OutsideRTH` values and adds `OptionPreMarket`, `limit_depth_level`, `trigger_count`, `monitor_price`, and `client_request_id`.
- Aligns `OrderTag` wire parsing with current upstream values and adds typed US order-query and execution option/response models.
- Adds regression coverage for routing, wire values, request construction, US response models, public exports, and method signatures.

## v0.8.9 (2026-07-20)

### Performance and API improvements

- WebSocket 24-bit frame length encoding/decoding no longer allocates temporary byte arrays and now validates oversized request bodies.
- Realtime quote caches reuse existing vector storage, enforce configured history limits, and accept `AbstractString` / `AbstractVector` inputs including views.
- Quote and Trade APIs now accept broader string and collection inputs while converting once to concrete protocol types at the wire boundary.
- Reduced avoidable allocations in decimal parsing, prefix normalization, JSON response parsing, OAuth token loading, error rendering, and content response construction.
- Removed unused imports and avoided unnecessary package-load work; package version lookup now works when the source module is included directly.

### Reliability and workflow

- Simplified the WebSocket authentication timeout task and added bounds checks for protocol frame sizes.
- Example and manual test scripts now run through guarded `main()` entry points, so including them does not open OAuth flows or send network requests.
- Expanded tests for typed query dictionaries, WebSocket 24-bit lengths, generic collection inputs, and bounded realtime caches.
- Updated locked dependencies, including HTTP.jl `2.5.5`, PrettyTables `3.4.2`, DataStructures `0.19.6`, and OrderedCollections `2.0.1`.

## v0.8.8 (2026-07-06)

### Fixes — Quote WebSocket 保活与重连对齐上游 Rust wsclient

- **修复空闲连接被 `1006 read idle timeout` 断开后不再恢复**：Quote 长连接的保活模型改为与上游一致——客户端不再主动发 WebSocket ping，改由服务端定期 ping 保活（HTTP.jl 自动回 PONG 并在收到任意帧时重置 read idle 计时器）。
  - 新增 WebSocket 专用常量 `WS_CONNECT_TIMEOUT = 5`（上游 `CONNECT_TIMEOUT`）、`WS_HEARTBEAT_TIMEOUT = 120`（上游 `HEARTBEAT_TIMEOUT`，作为 `read_idle_timeout`）、`WS_WRITE_TIMEOUT = 20`；此前 20s 的 `read_idle_timeout` 过于激进，且依赖 10s 客户端 ping 喂活。REST `HTTP_CLIENT` 仍用独立的 `DEFAULT_TIMEOUT`，不受影响。
  - 移除客户端 `start_heartbeat_loop`（主动 ping）循环。
- **消息循环在连接非正常终止时自动重连**：EOF / 1006 / 协议错误等不再仅 `disconnect!` 导致静默死亡，而是触发 `reconnect!`（优先 `session_id` 快速重连，失败回退完整认证重连），对齐上游 `main_loop err → run() reconnect`；仅显式 `InterruptException` 才停止。
- **快速重连后恢复订阅**：session 快速重连路径此前遗漏重新订阅，会导致 push 静默中断；现与上游一致，在两条重连路径后都调用 `on_reconnect` 恢复订阅。
- **连接建立/网络故障不再杀死 QuoteContext**：`run_quote_loop` 中 `get_otp`/`connect!` 等建连阶段的瞬时失败（如 TLS handshake timeout）改为按指数退避重试（`MAX_CONNECT_ATTEMPTS = 5`），而非直接终止后台 task；此前一次瞬时超时会关闭 `command_ch` 导致后续请求以 `408 Channel is closed` 失败。

### Dependencies

- HTTP.jl `2.4.0` → `2.5.4`（WebSocket read idle timeout 逐帧重置行为依赖此版本），PrettyTables `3.3.2` → `3.4.0`，Tables `1.12.1` → `1.13.0`。

## v0.8.7 (2026-06-29)

- 修复 `account_balance(ctx)` 解析：`cash_infos` 与 `frozen_transaction_fees` 现在会显式构造成 `CashInfo` / `FrozenTransactionFee`，避免 `JSON3.Object` 无法转换为嵌套结构体；`market` 字段同步解析为 `Market.T`。
- 修复 `cash_flow(ctx; ...)` 解析：支持上游返回数字枚举码（如 `direction: 1`、`business_type: 0`）、数字金额和 Unix timestamp 字段；`cash_flow` 改为从 `resp.data.list` 直接构造 `CashFlow`。
- `safeparse` 支持已是 numeric 的 enum / real API 值，减少 JSON 数字字段和字符串字段混用时的解析失败。
- 优化交易资产相关 REPL 显示：`Vector{CashFlow}`、`FundPositionsResponse`、`StockPositionsResponse` 现在输出简洁摘要，避免默认结构体全限定名噪音。

## v0.8.6 (2026-06-26)

- 同步上游 LongBridge OpenAPI v4.3.3：新增 `MarketProtocol.TradeStatus` / 顶层别名 `MarketTradeStatus`，`MarketTimeItem.trade_status` 与 `delay_trade_status` 改为 typed enum，并补齐 market 状态码表、显示名、label、归一化与判断 helper（含 `2001`、`123`/`1009`/`1010` 名称修正）。
- 修复 macrodata v2 detail 解析：`MacroeconomicResponse.info.periodicity` 与 `info.importance` 现在会从上游 `indicator.frequence` / `indicator.importance` 填充；v2 请求参数同步为 `market`、`start_date`、`end_date`。
- 按 Julia async/networking/performance 指南优化运行时路径：HTTP query string 构造减少中间分配并支持 vector 元素统一转字符串；Quote push 队列改为有界通道；长期后台 task 增加 `errormonitor`；少量并发 HTTP fan-out 改用 async I/O task 并避免共享参数 Dict。

## v0.8.5 (2026-06-22)

### New Features — 跟进上游 LongBridge OpenAPI（2 个 macrodata Fundamental API）

- **`FundamentalContext.macroeconomic_indicators(ctx; country=nothing, keyword=nothing, offset=nothing, limit=nothing)`**：宏观经济指标列表，对应 `GET /v2/quote/macrodata`，返回 `MacroeconomicIndicatorListResponse`（`data` 指标列表 + `count` 总数）。`country` 为 `MacroeconomicCountry.T` 枚举（`HongKong` / `China` / `UnitedStates` / `EuroZone` / `Japan` / `Singapore`），内部转 API 要求的全名（如 `"United States"`）；`keyword` 为指标名称模糊过滤。
- **`FundamentalContext.macroeconomic(ctx, id; start_date=nothing, end_date=nothing, offset=nothing, limit=nothing, sort="desc")`**：指定指标的历史数据，对应 `GET /v2/quote/macrodata/{id}`，返回 `MacroeconomicResponse`（`info` 元数据 + `data` 数据点 + `count` 总数）。`start_date`/`end_date` 接受 `"YYYY-MM-DD"` 字符串或 `Date`，按 v2 API 发送为 `start_date` / `end_date`；默认 `sort="desc"`，最新数据在前。
- **新增类型**：`MacroeconomicCountry`、`MacroeconomicImportance`（Low=1 / Medium=2 / High=3）、`MacroeconomicIndicator`、`MacroeconomicIndicatorListResponse`、`Macroeconomic`、`MacroeconomicResponse`。
- **字符串字段**：`MacroeconomicIndicator.name` / `.describe`、`Macroeconomic.unit` / `.unit_prefix` 均为 `String`；这些字段为 `null` 时兜底为空字符串，`MacroeconomicResponse.info` 为 `null` 时兜底为空结构。
- `release_at` / `next_release_at` / `start_date` 等 RFC3339 时间戳解析为 UTC `DateTime`（`Union{DateTime,Nothing}`，空串/null 为 `nothing`）。
- `test/test_v0_8_5_sync.jl`（9 个 testset，覆盖国家全名映射、importance 枚举、RFC3339 解析、字符串字段构造、null 兜底与方法签名）。

### Reference

初始宏观接口对应提交：[longbridge/openapi#540](https://github.com/longbridge/openapi/pull/540)（2026-06-11）；后续同步 macrodata v2 端点、关键字模糊过滤、字符串字段和默认倒序返回。

## v0.8.3 (2026-06-04)

### Changes — 跟进上游 LongBridge OpenAPI v4.3.0

- **`FundamentalContext.etf_asset_allocation(ctx, symbol)`**：新增 ETF 资产配置接口，对应 `GET /v1/quote/etf-asset-allocation`，返回 `AssetAllocationResponse`（holdings / regional / asset class / industry 分组）。
- **`QuoteContext.symbol_to_counter_ids(ctx, symbols)` / `resolve_counter_ids(ctx, symbols)`**：新增批量 symbol → counter_id 解析；`resolve_counter_ids` 本地目录优先，未知 symbol 批量请求远端并写入本地 counter cache。
- **`symbol_to_counter_id`**：同步上游 counter 目录逻辑，除 ETF 外也识别指数和窝轮；`.DJI.US` → `IX/US/.DJI`、`HSI.HK` → `IX/HK/HSI`、`10005.HK` → `WT/HK/10005`，并对纯数字港股代码去前导零。
- **内嵌 counter 目录刷新**：US ETF 列表 `4574 → 7250` 条，新增 index `648` 条和 warrant `17693` 条。

## v0.8.2 (2026-06-02)

- **`CalendarEventsResponse.next_date`**：新增财务日历分页游标，可作为下一次 `finance_calendar` 请求的 `start`，并保持同一个 `end_`。
- **`CalendarEventInfo.symbol`**：确认继续输出标准 symbol（如 `CRM.US`），而不是原始 `counter_id`（如 `ST/US/CRM`）。
- **HTTP.jl 2.x 兼容**：HTTP 客户端和 OAuth 回调响应适配 HTTP.jl 2.x API。

## v0.8.1 (2026-05-24)

### Changes — 跟进上游 LongPort SDK v4.2.1

- **`ScreenerContext` 端点全部迁移到 `/v1/quote/ai/screener/*`**：
  - `screener_recommend_strategies(ctx, market)` —— 新增 `market` 必传参数。
  - `screener_user_strategies(ctx, market)` —— 新增 `market` 必传参数。
  - `screener_strategy(ctx, id)` —— 改为 `GET /v1/quote/ai/screener/strategy/{id}`（id 在 path）；响应中 `filter.filters[].key` 自动剥离 `filter_` 前缀。
  - `screener_search(ctx, market; strategy_id=nothing, conditions=ScreenerCondition[], show=String[], page=0, size=20)` —— 重写为 Mode A（按 `strategy_id`，内部先拉策略再 POST）和 Mode B（用 `ScreenerCondition` 列表）。`DEFAULT_RETURNS`（7 列）始终包含，`show` 列追加。响应中 `items[].indicators[].key` 自动剥离 `filter_` 前缀。`page` 从 0 开始。
  - `screener_indicators(ctx)` —— 响应做两个后处理：`groups[].indicators[].key` 的 `filter_` 前缀剥离 + 由 `tech_indicators` 重组出 `tech_values = {tech_key => [{value, label}]}`。
- **新增 `ScreenerCondition` 结构** —— Mode B 用的类型化筛选条件（`key`、`min`、`max`、`tech_values`），替代上游旧版的字符串拼接。
- **`MarketContext` 排行榜接口前缀处理**：
  - `rank_categories` 响应中 `first_tags[].key` / `second_tags[].key` 的 `ib_` 前缀自动剥离。
  - `rank_list(ctx, key; ...)` 若 `key` 缺少 `ib_` 前缀会自动补上——配合 `rank_categories` 剥离后的干净 key 直接使用。
- **`OperatingFinancial.counter_id` → `OperatingFinancial.symbol`**：字段重命名 + 应用 `counter_id_to_symbol` 转换（如 `ST/US/AAPL` → `AAPL.US`）。

### Migration

```julia
# 旧（v0.8.0）
screener_recommend_strategies(sc)
screener_search(sc, "US", strategy_id, page, size)
of.counter_id   # "ST/US/AAPL"

# 新（v0.8.1）
screener_recommend_strategies(sc, "US")
screener_search(sc, "US"; strategy_id=12345, page=0, size=20)         # Mode A
screener_search(sc, "US"; conditions=[ScreenerCondition("pettm"; min="0", max="20")])  # Mode B
of.symbol       # "AAPL.US"
```

### Internals

- 新增 `Utils.json3_to_mutable`：递归把 `JSON3.Object`/`JSON3.Array` 转 `Dict{String,Any}`/`Vector{Any}`，供需要客户端后处理的端点使用。
- `test/test_v0_8_1_sync.jl`（9 个 testset，覆盖 `ScreenerCondition`、前缀剥离/补齐、`OperatingFinancial.symbol`、`json3_to_mutable`）。

### Reference

上游对应版本：[longbridge/openapi v4.2.1](https://github.com/longbridge/openapi/releases/tag/v4.2.1)（2026-05-23 发布）。

## v0.8.0 (2026-05-22)

### New Features — 跟进上游 LongPort SDK v4.2.0（19 个新 API + 1 个新 Context）

- **新 `ScreenerContext`（5 个方法）** —— 选股器：`screener_recommend_strategies`（推荐策略）、`screener_user_strategies`（我的策略）、`screener_strategy(id)`（策略详情）、`screener_search(market, strategy_id, page, size)`（按策略筛选）、`screener_indicators`（指标元数据）。上游均返回结构多变的 JSON，本端口统一以 `data::Any` 字段保留原始 JSON。
- **`FundamentalContext` +9 个方法** —— `business_segments`（最新业务分部）、`business_segments_history`（历史业务+地区分部）、`institution_rating_views`（机构评级分布历史时间序列）、`industry_rank(market, indicator, sort_type, limit)`（行业排名）、`industry_peers(counter_or_symbol, market; industry_id)`（行业同业链，节点 `next` 递归）、`financial_report_snapshot(symbol; report, fiscal_year, fiscal_period)`（财报快照含 vs 预期对比）、`shareholder_top`（主要股东排行）、`shareholder_detail(symbol, object_id)`（指定股东持仓明细）、`valuation_comparison(symbol, currency; comparison_symbols)`（估值对比含 PE/PB/PS 历史曲线，`history.date` 自动转 `DateTime`）。
- **`MarketContext` +3 个方法** —— `top_movers(markets, sort, limit; date)`（异动榜，对应上游重命名后的端点 `POST /v1/quote/market/stock-events`；`timestamp` 自动转 `DateTime`）、`rank_categories`（排行榜分类元数据）、`rank_list(key; need_article)`（指定分类的排行榜）。
- **`QuoteContext.short_trades(ctx, symbol; count=20)`** —— 新增做空成交端点，按 `symbol` 后缀自动选择 `/v1/quote/short-trades/hk` 或 `/v1/quote/short-trades/us`。

### Breaking changes（与上游对齐）

- **`short_positions` 签名与端点统一**：
  - 旧：`short_positions(ctx, symbol)` 固定走 `/v1/quote/short-positions/us`，参数固定 `last_timestamp=0, page_size=100`。
  - 新：`short_positions(ctx, symbol; count=20)` 按 `symbol` 后缀自动选择 `/hk` 或 `/us`，`last_timestamp` 取当前时间。
- **响应类型 typed**：
  - `ShortPosition` → 重命名并扩展为 `ShortPositionsItem`，新增 HK 字段 `amount`/`balance`/`cost`（与原有 US 字段并存，按品种填充对应字段）。
  - `ShortPositionsResponse` 不再含 `symbol`/`sources` 外层字段，仅保留 `data::Vector{ShortPositionsItem}`。
  - 新增 `ShortTradesItem` / `ShortTradesResponse`。
- **时间戳字段从 `String` 改为 `DateTime` (UTC)**：`ShortPositionsItem.timestamp`、`ShortTradesItem.timestamp`、`TopMoversEvent.timestamp`、`ValuationHistoryPoint.date` 均由原始 unix 秒（API 既返回字符串也返回整数）自动转换。沿用 v0.7 `FilingItem.published_at` 的做法。

### Migration

```julia
# 旧（v0.7.x）—— 美股专用
resp = short_positions(ctx, "AAPL.US")  # 固定查 100 条美股记录

# 新（v0.8.0）—— 美股
resp = short_positions(ctx, "AAPL.US"; count=20)
# 新（v0.8.0）—— 港股（端点自动切到 /short-positions/hk）
resp = short_positions(ctx, "700.HK"; count=20)

# 历史代码访问 ShortPosition 字段：
for item in resp.data
    println(item.timestamp, " ", item.rate, " ", item.current_shares_short)
end
# 注意：item 类型从 `ShortPosition` 改名为 `ShortPositionsItem`；
#       `timestamp` 现在是 `DateTime` 而不是 `String`。
```

### Internals

- 新 `Core/ScreenerProtocol.jl` 模块，5 个原始 JSON 包装结构（`data::Any`）。
- `Core/FundamentalProtocol.jl` 末尾追加 v4.2.0 的 21 个新类型（含递归的 `IndustryPeerNode`）。
- `Core/MarketProtocol.jl` 末尾追加 `TopMoversStock/Event/Response`、`RankListItem/Response`、`RankCategoriesResponse`。
- `Core/QuoteProtocol.jl` 中的 `ShortPosition*` 类型保留为 `Quote.jl` 内的定义（与现状一致）；重写为新结构。
- 精编预热：`ScreenerContext(cfg)` 加入 `@compile_workload`。

### Reference

上游对应版本：[longbridge/openapi v4.2.0](https://github.com/longbridge/openapi/releases/tag/v4.2.0)（2026-05-22 发布）。

## v0.7.0 (2026-05-19)

### New Features — 补齐与上游 LongPort SDK Rust v4.1.0 的完全同步（130 个方法 1:1 对齐）

- **新 `AssetContext`（2 个方法）** —— `statements(ctx, type; page, page_size)` 与 `statement_download_url(ctx, file_key)`，对应上游 `/v1/statement/list` 和 `/v1/statement/download`。新增 `StatementType.{Daily, Monthly}` 枚举与 `StatementItem`/`GetStatementListResponse`/`GetStatementResponse` 结构。
- **`QuoteContext.filings(ctx, symbol)`** —— 公司公告列表（REST `/v1/quote/filings`），`publish_at` unix 秒自动转 `DateTime`。新增 `FilingItem` 结构。
- **`QuoteContext.quote_package_details(ctx)`** —— 当前账户已订阅的行情包详情列表（`Vector{QuotePackageDetail}`，含 `key/name/description/start_at/end_at`）。

### Behavior changes（**破坏性**）

- **`realtime_quote` 语义变更**：原本是「向服务器一次性查询」，现在改为「读本地缓存的最新推送行情」，与 `realtime_depth`/`realtime_brokers`/`realtime_trades` 一致（这是 Rust SDK 的语义）。
  - 旧行为迁移到新方法 **`quote_snapshot(ctx, symbols)`**（一次性服务器请求，仍返回 `DataFrame`）。
  - 新 `realtime_quote(ctx, symbol::String)` 返回单条 `Union{Nothing, PushQuote}`；`realtime_quote(ctx, symbols::Vector{String})` 返回 `Vector{Union{Nothing, PushQuote}}`。
- **`member_id` / `quote_level` 现在会真正拉取**：之前是返回零值的桩。`QuoteContext` 在 WebSocket 鉴权成功后会主动发 `QueryUserQuoteProfile (cmd=4)`，把 `member_id`、`quote_level`、`quote_package_details` 落到 `InnerQuoteContext`。失败只 warn 不阻断。

### Internals

- `QuoteProtocol.jl` 新增手写 protobuf 编解码：`UserQuoteProfileRequest`、`UserQuoteProfileResponse`、`QuotePackageDetail`。`UserQuoteLevelDetail.by_package_key` 是 proto `map<string, PackageDetail>`，按 protobuf 规范展开为 entry 子消息（field 1=key, field 2=value），跳过暂不消费的 `by_market_code` / `rate_limit` / `subscribe_limit`。
- `Config.language` (`Language.{ZH_CN,ZH_HK,EN}`) 按上游 wire 格式转 `"zh-CN"` / `"zh-HK"` / `"en"`。

### Migration

```julia
# 旧（v0.6.x）
df = realtime_quote(ctx, ["AAPL.US", "TSLA.US"])

# 新（v0.7.0）
df = quote_snapshot(ctx, ["AAPL.US", "TSLA.US"])  # 服务器查询，DataFrame

# 想读本地缓存（订阅后才有数据）
subscribe(ctx, ["AAPL.US"], [SubType.QUOTE])
q = realtime_quote(ctx, "AAPL.US")                # Union{Nothing, PushQuote}
```

### Reference comparison tooling

- `.upstream/` 目录加入 `.gitignore`，可用于本地克隆 `longbridge/openapi` 做 1:1 方法对比。

## v0.6.0 (2026-05-18)

### New Features — 移植上游 LongPort SDK v4.1.0 的 9 个新 Context（共 70 个新方法、~5,100 行）

P0（HTTP-only 只读分析，4 个 Context + QuoteContext 扩展）：

- **`FundamentalContext`** — 20 个方法：财报、分析师评级、股息、EPS 预测、一致预期、估值、行业对比、公司概况、高管、股东、基金持仓、公司行动、回购、多维度评级
- **`MarketContext`** — 9 个方法：市场状态、券商持仓（top/明细/日度）、A/H 溢价（K 线/分时）、成交统计、异动、指数成份股
- **`CalendarContext`** — `finance_calendar` 支持 8 种事件类别（财报/分红/拆股/IPO/宏观/休市/会议/合并）
- **`PortfolioContext`** — 5 个方法：汇率、盈亏分析（总览 + 按市场 + 单只明细 + 流水）
- **`QuoteContext`** — 4 个新方法：`short_positions`、`option_volume`、`option_volume_daily`、`update_pinned`

P1（社区/计划管理，4 个 Context）：

- **`AlertContext`** — 4 个方法：价格提醒 CRUD（`list_alerts`/`add_alert`/`update_alert`/`delete_alerts`）
- **`SharelistContext`** — 8 个方法：社区自选股列表（`list_sharelists`/`sharelist_detail`/`popular_sharelists`/`create_sharelist`/`delete_sharelist`/`add_sharelist_securities`/`remove_sharelist_securities`/`sort_sharelist_securities`）
- **`DCAContext`** — 12 个方法：定投全生命周期（`list_dca`/`create_dca`/`update_dca`/`pause_dca`/`resume_dca`/`stop_dca`/`dca_history`/`dca_stats`/`dca_check_support`/`dca_calc_date`/`dca_set_reminder`）
- **`ContentContext`** — 7 个方法：社区话题与资讯（`my_topics`/`create_topic`/`topics_by_symbol`/`topic_detail`/`topic_replies`/`create_topic_reply`/`news`）

### Architecture

- **HTTP-only Context 不用 actor pattern** — 新 Context 都是简单的 `struct X; config::Settings; end`，直接调 `Client.http_get/post/put/delete`。`institution_rating` / `profit_analysis` 用 `Threads.@spawn` 真并行 fan-out 调用两个端点。
- **typed enums via `EnumX.@enumx`** — 所有 API 参数都是类型安全的（`FinancialReportKind`、`CalendarCategory`、`AlertCondition`、`DCAFrequency` 等共 14 个新枚举）。
- **`DecFP.Dec64` 用于货币/价格/比率字段** — 匹配上游 `rust_decimal::Decimal`，避免 Float64 在分红/盈亏计算的精度问题。`_parse_optional_decimal` 对 `""`、`null`、`"--"` 等占位符统一返回 `nothing`。
- **`MarketCtx/` 文件夹（类型名仍叫 `MarketContext`）** — 避免与 `Constant.Market` 枚举命名冲突。
- **`Client.http_delete` 支持 body** — Alert/Sharelist 的 DELETE 接口需要 JSON body。
- **方法命名加前缀避免顶层冲突** — `list_alerts`/`list_sharelists`/`list_dca` 等（Rust 用方法绑定可全叫 `list`，Julia 顶层导出需要消歧）。

### New Utilities (`Core/Utils.jl`)

- `Dec64` 重导出（无需 `using DecFP`）
- `symbol_to_counter_id("TSLA.US") → "ST/US/TSLA"`（含 4574 行嵌入式美股 ETF 表，懒加载）
- `index_symbol_to_counter_id("HSI.HK") → "IX/HK/HSI"`
- `counter_id_to_symbol("ST/HK/700") → "700.HK"`
- `_parse_optional_decimal` 容错占位符

### Dependencies

- 新增 `DecFP = "1"`

### Tests

- 烟测覆盖 240 项：构造、JSON 反序列化、枚举映射、占位符容错；联机端到端测试通过 `examples/p0_analytics.jl` 与 `examples/p1_community.jl` 手验。

### Examples

- 新增 `examples/p0_analytics.jl` — 4 个新 Context 的全部代表性调用
- 新增 `examples/p1_community.jl` — 价格提醒 / 自选股 / 定投 / 社区 的全套用法（写操作默认注释掉）

## v0.5.2 (2026-05-03)

### Bug fixes

- **`get_otp` 与 `refresh_token` 仍调用旧 `get`**：v0.5.1 把 HTTP 辅助函数从 `get`/`post`/`put`/`delete` 改名为 `http_get` 等，但 `Client.jl::get_otp` (line 197) 和 `Client.jl::refresh_token` (line 175) 内部还在用 `get(config, ...)`。重命名后这两个调用变成 `Base.get(::Settings, ::String)`，立刻报 `MethodError`。修：改为 `http_get(config, ...)`。

## v0.5.1 (2026-05-03)

### Bug fixes

- **消息循环立即崩溃**：`v0.5.0` 在 `Client.jl::start_message_loop` 里用 `get(client.pending, request_id, nothing)` 派发响应。但 `Client.jl:148` 早就定义了一个 `get(config::Config.Settings, path::String; params)` HTTP 辅助函数，在 `Client` 模块内屏蔽了 `Base.get`。结果认证响应一到就抛 `MethodError`，连接直接断掉。修：把 4 个 HTTP 辅助函数从 `get`/`post`/`put`/`delete` 改名为 `http_get`/`http_post`/`http_put`/`http_delete`，停止屏蔽 `Base` 名字（julia-style 第 18 条）；同步更新 `Trade.jl` 和 `Quote.jl` 的两处 `Client.get` 调用点。这些函数都不在 `LongBridge` 顶层导出，仅供内部使用。

## v0.5.0 (2026-05-03)

### Bug Fixes

- **OAuth `build` 永久阻塞**：`authorize!` 中的 `@sync` + `Timer` 组合导致即使浏览器授权完成，仍要等满 5 分钟超时才返回。重写为单 `Channel{Tuple{Symbol,String}}(1)` + `Timer(callback)`，回调即时唤醒。
- **Trade 推送 pipeline 完全无法工作**：
  - `Trade/TradePush.jl` 中本地复制了一个错误结构的 `PushOrderChanged`（字段全是 `String`），与协议层定义不一致；调用 `PushOrderChanged()` 无参构造不存在；`PB` 别名未导入。
  - `Trade/Trade.jl` 中 `PB.decode(IOBuffer(body), Notification)` 调用错误——`PB.decode` 期望 `AbstractProtoDecoder`。
  - 修：重写 TradePush 使用协议层的真实 `PushOrderChanged`，按 `ContentType.CONTENT_JSON` 解析 `Notification.data`；用 `Base.invokelatest` 调用回调；修正 decode 调用。
- **`set_on_candlestick(ctx, cb)` 抛 `UndefVarError`**：调用了不存在的 `QuotePush.set_on_candlestick!`。补齐 `QuotePush.Callbacks.candlestick` 字段、`handle_candlestick`、`set_on_candlestick!`，并在 `PushEventDetail` 中加入 `CandlestickEvent`。
- **`LongportError` 旧符号残留** (Trade/Trade.jl:94)：清理为 `LongBridgeError`，并将 `e.code == "ws-disconnected"` 这种类型不匹配的比较改为 `occursin("WebSocket", e.message)`。
- **`LongBridgeException` 旧符号残留** (Client.jl, Config.jl, Quote.jl 共 5 处)：替换为 `LongBridgeError`。

### Performance

- **`ws_request` 不再 busy-wait**：原实现每次 API 调用都 `while sleep(0.01)` 轮询 `pending_responses::Dict`，最差额外 10ms 延迟。改为每个 request 一个 `Channel{Tuple{UInt8,Vector{UInt8}}}(1)`、`take!` 阻塞唤醒，`Timer(callback) close(ch)` 实现超时；新增 `WSClient.send_lock::ReentrantLock` 保证 (alloc seq_id + register channel + send packet) 原子。
- **`connect!` 认证等待不再 busy-wait**：原实现 `while !connected sleep(0.1)` 轮询。改为 `WSClient.auth_event::Threads.Event`，认证响应到达消息循环时 `notify`，`connect!` 端 `wait` 阻塞，配合 `Timer` 实现 30s 超时。
- **Channel 类型收紧**：`InnerQuoteContext.command_ch`、`InnerTradeContext.command_ch` 从 `Channel{Any}` → `Channel{AbstractCommand}`；Quote 的推送通道从 `Channel{Any}` → `Channel{Tuple{UInt8, Vector{UInt8}}}`。
- **删除死缓存字段**：`InnerQuoteContext` 中 4 个 `Vector{Any}` 类型的 cache 字段 (`cache_participants`/`cache_issuers`/`cache_option_chain_*`) 从未被任何函数读写，删除。

### API

- **`Config.config` → `Config.Settings`**：类型名改为 CamelCase 符合风格惯例；`const config = Settings` 别名保留，`Config.config(...)` 仍然 work。`Settings` 同时在顶层导出。
- **`set_on_candlestick(ctx, cb)`** 现在真正工作（之前直接报错）。

### Workflow

- **PrecompileTools 工作负载**：在 `LongBridge.jl` 顶层加 `@compile_workload`，预热 `Config.Settings`、`OAuth.OAuthToken`、`LongBridgeError` 构造路径，降低 TTFX。
- **Revise 移出 `[deps]`**：之前作为运行时硬依赖不合理。现仅在 `[extras]+[targets].test`，使用方按需 `using Revise`。

### Style cleanup

- 删 `__precompile__()`（Julia 1.5+ 默认行为）。
- 删 `Core/QuoteProtocol.jl` 中 16 处 `show(io, x::T) = ...`——未加 `Base.` 前缀，定义在模块本地永远不会被 `print`/`display` 调用，是死代码（`EnumX` 已自动注册 `Base.show`）。
- `set_on_quote/depth/brokers/trades/candlestick` (Quote.jl)、`set_on_order_changed` (Trade.jl)、各 `set_on_*!` (QuotePush/TradePush) 改为单行赋值式，去掉过严的 `cb::Function` 注解。
- `Core/Utils.jl:80` 去除 `if` 条件外的多余括号。

## v0.4.0 (2026-03-14)

### Breaking Changes

- **SDK Renamed**: Module renamed from `LongPort` to `LongBridge` (`using LongBridge`)
- **Error Type Renamed**: `LongPortError` → `LongBridgeError`

### New Features

- **OAuth 2.0 Authentication**: Added `OAuth` module with browser-based authorization code flow
  - `OAuthBuilder("client-id") |> build(open_url_fn)` for one-line setup
  - Automatic token persistence to `.tokens/<client_id>` and transparent refresh
  - `Config.from_oauth(oauth_handle)` to create config from OAuth handle
  - Dual auth mode in Client: OAuth (Bearer token) and API Key (HMAC signature)

### Fixes

- Fixed extra `Bearer ` prefix in API Key mode HMAC signature

### Other

- Removed `TagBot.yml` workflow
- Updated dependencies (HTTP 1.11, ProtoBuf 1.3, etc.)

## v0.3.1 (2026-01-25)

### Performance Optimizations

- **Type Stability**: Made struct fields type-stable across all modules:
  - `Commands.jl`: Made `HttpPostCmd{B}` and `HttpPutCmd{B}` parametric to avoid `body::Any` boxing
  - `Quote.jl`: Made `GenericRequestCmd{R,T}` parametric for type-stable request/response handling
- **Memory Allocation Reduction**:
  - `Client.jl`: `sign()` uses `IOBuffer` + `print()` instead of string interpolation to reduce intermediate allocations
  - `Client.jl`: `send_request_packet()` uses pre-sized `IOBuffer(sizehint=...)` and writes body_len bytes directly instead of creating intermediate array
  - `Client.jl`: Replaced `"quote_response_$(id)"` with `string("quote_response_", id)` for faster string creation

### Breaking Changes

- **Struct Type Changes**: Several struct types are now parametric:
  - `HttpPostCmd{B}` and `HttpPutCmd{B}` in `Commands` (was non-parametric)
  - `GenericRequestCmd{R,T}` in `Quote` (was non-parametric)

## v0.3.0 (2026-01-23)

### New Features

- **RealtimeStore**: Added local data caching for WebSocket push events
  - `RealtimeStore{Q,D,B,T,C}` parametric struct in Cache module
  - Thread-safe storage with `ReentrantLock`
  - Automatically caches all push data (quotes, depth, brokers, trades)

- **Realtime Data Access Methods**: New methods to read cached push data
  - `realtime_depth(ctx, symbol)` - Get cached depth data
  - `realtime_brokers(ctx, symbol)` - Get cached broker queue
  - `realtime_trades(ctx, symbol; count)` - Get cached trades
  - `realtime_candlesticks(ctx, symbol, period; count)` - Get cached K-lines

- **Candlestick Subscription**: New methods for K-line subscription
  - `subscribe_candlesticks(ctx, symbol, period; count)` - Subscribe and get initial data
  - `unsubscribe_candlesticks(ctx, symbol, period)` - Unsubscribe and clear cache

### Breaking Changes

- **Struct Type Changes**: Several struct types are now parametric, which may affect code that explicitly typed these structs:
  - `LongBridgeError{T}` (was `LongBridgeError`)
  - `PushEvent{T}` in `QuotePush` and `TradeProtocol`
  - `CacheItem{T}` in `Cache`

### Performance Optimizations

- **Type Stability**: Made struct fields type-stable across all modules:
  - `Cache.jl`: Fixed `CacheItem{T}` parametric type, typed callbacks with `F where F`
  - `Errors.jl`: Made `LongBridgeError{T}` parametric with typed payload
  - `TradeProtocol.jl`: Made `PushEvent{T}` parametric
  - `QuotePush.jl`: Made `PushEvent{T}` parametric
  - `TradePush.jl`: Changed `AbstractString` to `String` in `PushOrderChanged`
  - `Quote.jl`: Changed `cache_trading_sessions` from `SimpleCache{Any}` to `SimpleCache{DataFrame}`
- **Typed Arrays**: Replaced untyped `[]` with typed arrays (`String[]`, `K[]`) in `Cache.jl` and `Client.jl` to avoid `Vector{Any}`
- **Pre-allocation**: Added `@inbounds` for hot loops in `Utils.jl`
- **Code Cleanup**: Removed `@show` debug statement from `history_candlesticks_by_offset`

### Refactoring

- **`disconnect!` Function**: Moved `disconnect!` implementations back to `Quote.jl` and `Trade.jl` modules (type defines methods pattern)
- **Module Cleanup**: Removed unused `__init__` function from `LongBridge.jl`

### Bug Fixes

- **QuoteProtocol.jl**: Fixed `ProtoBuf.ProtoBuf.AbstractProtoEncoder` typo → `ProtoBuf.AbstractProtoEncoder`
- **test/runtest.jl**: Fixed config constructor calls to use correct parameter names and added required `token_expire_time`

## v0.2.9 (2025-08-25)

### Bug Fixes

- **WebSocket Connection**: Fixed a critical bug where the `config` object was not being passed to the `WSClient` constructor in the `Quote` and `Trade` contexts. This caused connection failures by preventing necessary parameters, such as `enable_overnight`, from being correctly configured.

## v0.2.8 (2025-08-18)

### New Features

- **Intraday Data**: The `intraday` function now supports a `trade_session` parameter, allowing users to fetch data for specific trading sessions (e.g., pre-market, post-market).

### Refactoring

- **`disconnect!` Function**: Moved the `disconnect!` function from the `Quote` and `Trade` modules to the main `LongBridge` module, using multiple dispatch to handle both `QuoteContext` and `TradeContext` types. This simplifies the API and improves code organization.

## v0.2.7 (2025-08-15)

### Major Improvements

- **Dependencies & Compatibility**: Updated `Project.toml` with strict `[compat]` bounds for all dependencies and raised the minimum Julia version to `1.10` for better performance and stability.
- **WebSocket Stability**: Implemented a robust WebSocket handling mechanism, including:
    - Heartbeat (ping/pong) to keep connections alive.
    - Automatic re-subscription of topics upon reconnection.
- **HTTP Performance**: Introduced `HTTP.ConnectionPool` to reuse connections, significantly reducing latency for frequent API calls. Added timeout and retry strategies for GET requests.
- **Protocol Correctness**: Ensured all `@enum` types have explicit integer values matching the server-side protocol, preventing potential misinterpretations.
- **Error Handling**: Replaced the basic exception type with a more informative `Long
