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

/// A conversation the model has no room for, as providers and agents say it. Too many tokens a minute are something
/// else, and so is a long wait.
@Test(arguments: [
    ("Prompt is too long: 214300 tokens > 200000 maximum", true),
    ("This model's maximum context length is 128000 tokens. However, your messages have 131072.", true),
    ("Your input exceeds the context window of this model.", true),
    ("input length and `max_tokens` exceed context limit: 190000 + 20000 > 200000", true),
    ("The input token count (1050000) exceeds the maximum number of tokens allowed (1048576).", true),
    ("This model's maximum prompt length is 131072 but the request contains 140000 tokens.", true),
    ("429 Request too large on tokens per minute (TPM): Limit 30000", false), ("The request took too long", false)
])
func aFullContextIsTold(reason: String, isFull: Bool) { #expect(ProviderError.isTooLong(reason) == isFull) }
