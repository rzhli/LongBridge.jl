module RequestPolicy

using Base64: base64decode
using JSON
using URIs: URI, ParseError
using ..Utils: JSONObject
using ..Errors: InvalidRequestPath, LongBridgeError, SIGNALS_NOT_AVAILABLE_CODE, SIGNALS_NOT_AVAILABLE_MESSAGE

function _ascii_lowercase(text::AbstractString)
    s = String(text)
    bytes = codeunits(s)
    any(b -> UInt8('A') <= b <= UInt8('Z'), bytes) || return s
    out = Vector{UInt8}(undef, length(bytes))
    @inbounds for i in eachindex(bytes)
        b = bytes[i]
        out[i] = (UInt8('A') <= b <= UInt8('Z')) ? (b + 0x20) : b
    end
    String(out)
end

function _hex_nibble(b::UInt8)
    UInt8('0') <= b <= UInt8('9') && return b - UInt8('0')
    UInt8('a') <= b <= UInt8('f') && return b - UInt8('a') + 0x0a
    UInt8('A') <= b <= UInt8('F') && return b - UInt8('A') + 0x0a
    return 0xff
end

function _utf8_lossy(bytes::Vector{UInt8})
    text = String(bytes)
    isvalid(text) && return text
    raw = codeunits(text)
    n = length(raw)
    io = IOBuffer(sizehint = n)
    i = 1
    @inbounds while i <= n
        b = raw[i]
        if b < 0x80
            write(io, b)
            i += 1
        elseif 0xc2 <= b <= 0xdf && i + 1 <= n && (raw[i + 1] & 0xc0) == 0x80
            write(io, b, raw[i + 1])
            i += 2
        elseif ((b == 0xe0 && i + 2 <= n && 0xa0 <= raw[i + 1] <= 0xbf) ||
                ((0xe1 <= b <= 0xec || 0xee <= b <= 0xef) && i + 2 <= n && (raw[i + 1] & 0xc0) == 0x80) ||
                (b == 0xed && i + 2 <= n && 0x80 <= raw[i + 1] <= 0x9f)) &&
               (raw[i + 2] & 0xc0) == 0x80
            write(io, b, raw[i + 1], raw[i + 2])
            i += 3
        elseif ((b == 0xf0 && i + 3 <= n && 0x90 <= raw[i + 1] <= 0xbf) ||
                (0xf1 <= b <= 0xf3 && i + 3 <= n && (raw[i + 1] & 0xc0) == 0x80) ||
                (b == 0xf4 && i + 3 <= n && 0x80 <= raw[i + 1] <= 0x8f)) &&
               (raw[i + 2] & 0xc0) == 0x80 && (raw[i + 3] & 0xc0) == 0x80
            write(io, b, raw[i + 1], raw[i + 2], raw[i + 3])
            i += 4
        else
            write(io, 0xef, 0xbf, 0xbd) # U+FFFD replacement character
            i += 1
        end
    end
    String(take!(io))
end

function _percent_decode_lossy(path::AbstractString)
    s = String(path)
    isvalid(s) && !occursin('%', s) && return s
    raw = codeunits(s)
    n = length(raw)
    out = Vector{UInt8}()
    sizehint!(out, n)
    i = 1
    @inbounds while i <= n
        if raw[i] == UInt8('%') && i + 2 <= n
            hi = _hex_nibble(raw[i + 1])
            lo = _hex_nibble(raw[i + 2])
            if hi != 0xff && lo != 0xff
                push!(out, (hi << 4) | lo)
                i += 3
                continue
            end
        end
        push!(out, raw[i])
        i += 1
    end
    _utf8_lossy(out)
end

function _parse_claims(text::AbstractString)
    isvalid(text) || return nothing
    try
        claims = JSON.parse(text)
        claims isa JSONObject ? claims : nothing
    catch err
        err isa InterruptException && rethrow()
        nothing
    end
end

function _string_claim(claims, field)
    isnothing(claims) && return nothing
    value = get(claims, field, nothing)
    value isa AbstractString || return nothing
    trimmed = strip(value)
    isempty(trimmed) ? nothing : String(trimmed)
end

function _token_claims(token::AbstractString)
    parts = split(chopprefix(token, "Bearer "), '.'; limit = 3)
    length(parts) >= 2 || return nothing
    payload = rstrip(parts[2], '=')
    occursin(r"\A[A-Za-z0-9_+/\-]+\z", payload) || return nothing
    remainder = mod(ncodeunits(payload), 4)
    remainder == 1 && return nothing
    encoded = replace(payload, '-' => '+', '_' => '/') * repeat("=", mod(-remainder, 4))
    _parse_claims(String(base64decode(encoded)))
end

function _subject_or_top(claims, subject, field)
    nested = _string_claim(subject, field)
    isnothing(nested) ? _string_claim(claims, field) : nested
end

function _account_info(token::AbstractString)
    claims = _token_claims(token)
    isnothing(claims) && return (channel = nothing, app_id = nothing)
    subject = get(claims, :sub, nothing)
    nested = subject isa AbstractString ? _parse_claims(subject) : nothing
    channel = @something _string_claim(claims, :ac) _subject_or_top(claims, nested, :account_channel) "lb"
    (; channel, app_id = _subject_or_top(claims, nested, :app_id))
end

"""
Read the account channel from an access token without verifying its claims.
An undecodable token yields `nothing`; a decoded token without a channel yields `"lb"`.
"""
account_channel(token::AbstractString) = _account_info(token).channel

"""
    app_id(token::AbstractString) -> Union{String,Nothing}

Read the app ID from the JSON string in `sub`, then from the top-level `app_id`.
Values are trimmed; blank or non-string values are skipped. Returns `nothing` for
an undecodable token or a missing app ID. Like `account_channel`, this does not
verify the token.
"""
app_id(token::AbstractString) = _account_info(token).app_id

"""
Whether an access token belongs to a Longbridge Hong Kong account.
True for `lb`, `lb_hk`, missing channels and undecodable tokens. Channels
containing `papertrading` count only for the `longbridge` app. Comparisons
ignore surrounding whitespace and ASCII case.
"""
function is_hong_kong_account(token::AbstractString)
    account = _account_info(token)
    isnothing(account.channel) && return true
    channel = _ascii_lowercase(account.channel)
    channel in ("lb", "lb_hk") && return true
    occursin("papertrading", channel) && !isnothing(account.app_id) &&
        _ascii_lowercase(account.app_id) == "longbridge"
end

function check_signals_account(token::AbstractString)
    if is_hong_kong_account(token)
        throw(LongBridgeError(SIGNALS_NOT_AVAILABLE_CODE, SIGNALS_NOT_AVAILABLE_MESSAGE))
    end
    return nothing
end

const _MAX_PATH_DECODES = 5

function _normalized_signals_path(path::AbstractString)
    cleaned = replace(path, '\t' => "", '\n' => "", '\r' => "", '\\' => '/')
    pathname = first(split(cleaned, ('?', '#'); limit = 2))
    segments = SubString{String}[]
    for segment in split(pathname, '/'; keepempty = false)
        name = first(split(segment, ';'; limit = 2))
        normalized = _ascii_lowercase(name)
        normalized in ("", ".", "%2e") && continue
        if normalized in ("..", ".%2e", "%2e.", "%2e%2e")
            isempty(segments) || pop!(segments)
        else
            push!(segments, name)
        end
    end
    length(segments) >= 2 && _ascii_lowercase(segments[1]) == "v1" && _ascii_lowercase(segments[2]) == "signals"
end

function is_signals_path(path::AbstractString; wire::Bool = false)
    current = isvalid(path) ? String(path) : _utf8_lossy(Vector{UInt8}(codeunits(String(path))))
    for depth in 0:_MAX_PATH_DECODES
        if wire
            lowered = _ascii_lowercase(current)
            (lowered == "/v1/signals" || startswith(lowered, "/v1/signals/")) && return true
        end
        _normalized_signals_path(current) && return true
        depth == _MAX_PATH_DECODES && break
        decoded = _percent_decode_lossy(current)
        decoded == current && break
        current = decoded
    end
    return false
end

function _http_endpoint(url::URI)
    scheme = _ascii_lowercase(url.scheme)
    scheme in ("http", "https") || return nothing
    isempty(url.host) && return nothing
    occursin(r"[\s\\]", url.host) && return nothing
    port = isempty(url.port) ? (scheme == "http" ? 80 : 443) : tryparse(UInt16, url.port)
    isnothing(port) && return nothing
    (scheme, _ascii_lowercase(url.host), port, url.userinfo)
end

function _parse_http_endpoint(base_url::String, path::String)
    base = try
        URI(base_url)
    catch err
        err isa Union{ParseError,ArgumentError} || rethrow()
        throw(InvalidRequestPath(path, base_url))
    end
    endpoint = _http_endpoint(base)
    isnothing(endpoint) && throw(InvalidRequestPath(path, base_url))
    endpoint
end

function validate_request_target(base_url::String, path::String)
    startswith(path, '/') || throw(InvalidRequestPath(path, base_url))
    _parse_http_endpoint(base_url, path)
    return nothing
end

function request_url(base_url::String, path::String, query::String)
    startswith(path, '/') || throw(InvalidRequestPath(path, base_url))
    base_endpoint = _parse_http_endpoint(base_url, path)
    url = try
        URI(base_url * path * (isempty(query) ? "" : "?" * query))
    catch err
        err isa Union{ParseError,ArgumentError} || rethrow()
        throw(InvalidRequestPath(path, base_url))
    end
    _http_endpoint(url) == base_endpoint || throw(InvalidRequestPath(path, base_url))
    url
end

end # module RequestPolicy
