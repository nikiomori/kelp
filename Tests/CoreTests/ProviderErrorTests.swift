import Core
import Testing

/// What a provider says is read out of the JSON it comes in. Anything else stays as it was printed.
@Test(arguments: [
    ("Connection error.", "Connection error."),
    (#"429: {"message":"Too many requests","type":"rate_limit_error"}"#, "429: Too many requests"),
    (#"{"error": {"message": "Not supported", "code": 400}}"#, "Not supported"),
    (#"400 {"error":{"message":"{\"error\":{\"message\":\"Prompt is too long\"}}"}}"#, "400 Prompt is too long"),
    (
        #"429: {"message":"Provider error","metadata":{"raw":"{\"error\":{\"message\":\"Slow down\"}}"}}"#
            + "\n" + #"{"error":{"message":"Slow down"}}"#, "429: Slow down"
    ),
    (#"502: {"error":{"message":"Provider error","metadata":{"raw":"Bad gateway"}}}"#, "502: Bad gateway"),
    (#"400 {"message":"Not \"high\", or lower","choices":["a","#, #"400 Not "high", or lower"#),   // cut short
    (#"404 {"detail":"No such model"}"#, "404 No such model"),
    ("[API Error: 400 Not supported]", "400 Not supported"),
    (#"[API Error: 429: {"message":"Too many requests"}]"#, "429: Too many requests"),
    (#"{"error":"model not found"}"#, "model not found"), (#"500 {"code":1}"#, #"500 {"code":1}"#),
    ("400 Too long (code=400) raw-http-request=/Users/me/.omp/logs/a b.json", "400 Too long (code=400)"),
    ("Bad { brace", "Bad { brace"), ("a {b} c", "a {b} c")
])
func aProvidersErrorInWords(printed: String, words: String) { #expect(ProviderError.words(printed) == words) }
