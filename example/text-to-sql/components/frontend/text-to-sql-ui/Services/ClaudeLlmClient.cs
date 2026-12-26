// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 4231e854-fcb8-4fa1-8137-1099ba6367eb
// This SQL generator uses the Anthropic Messages API.
// See https://yuruna.link/4286c679-0007

using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace TextToSqlUi.Services;

public sealed class ClaudeLlmClient : ISqlGenerator, IDisposable
{
    private readonly HttpClient _http;
    private readonly ILogger<ClaudeLlmClient> _log;
    private readonly string _model;

    private const string ANTHROPIC_API_URL = "https://api.anthropic.com/v1/messages";
    private const string DEPENDENCY = "anthropic";
    private const string ANTHROPIC_VERSION = "2023-06-01";
    private const string DEFAULT_MODEL = "claude-opus-4-8";

    // The default HttpClient timeout of 100 seconds applies to one request only.
    // A shorter timeout lets the client try again before the retry budget expires.
    private static readonly TimeSpan http_timeout = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan retry_window = TimeSpan.FromSeconds(90);

    private static readonly string system_prompt = @"
You are a read-only SQL agent for a SaaS subscription analytics database.

Your job:
1. Receive a question and a schema slice.
2. Reason step by step about which tables and joins are needed.
3. Return a safe, read-only SELECT statement -- or refuse if you cannot.

Hard rules:
- ONLY generate SELECT statements. Never INSERT, UPDATE, DELETE, DROP, TRUNCATE, ALTER, GRANT.
- NEVER select PII columns: customer.email, customer.phone, or any column ending in _pii.
- If the question is ambiguous or outside the schema, refuse honestly.
- If you are not confident, refuse. Do not hallucinate table or column names.
- Always add a LIMIT clause (max 200 rows) unless the query is an aggregate.

Return your response using the generate_sql tool.
In the plan field, show your step-by-step reasoning before arriving at the SQL.
".Trim();

    private static readonly object tool_definition = new
    {
        name = "generate_sql",
        description = "Return the SQL query and reasoning for the user's question, or a refusal.",
        input_schema = new
        {
            type = "object",
            properties = new
            {
                plan = new
                {
                    type = "string",
                    description = "Step-by-step reasoning shown in the agent timeline UI."
                },
                sql = new
                {
                    type = "string",
                    description = "Raw SELECT SQL, no markdown fences. Empty string if refused."
                },
                refused = new
                {
                    type = "boolean",
                    description = "True if the question cannot be safely answered."
                },
                refusal_reason = new
                {
                    type = "string",
                    description = "Human-readable reason for refusal. Empty string if not refused."
                }
            },
            required = new[] { "plan", "sql", "refused", "refusal_reason" }
        }
    };

    public ClaudeLlmClient(string api_key, ILogger<ClaudeLlmClient> log, string? model = null)
    {
        _log = log;
        _model = model ?? DEFAULT_MODEL;
        _http = new HttpClient { Timeout = http_timeout };
        _http.DefaultRequestHeaders.Add("x-api-key", api_key);
        _http.DefaultRequestHeaders.Add("anthropic-version", ANTHROPIC_VERSION);
        _http.DefaultRequestHeaders.Accept.Add(
            new MediaTypeWithQualityHeaderValue("application/json"));
    }

    public void Dispose() => _http.Dispose();

    public async Task<SqlDecision> GenerateSqlAsync(
        string question, string schema_slice, CancellationToken ct = default)
    {
        var user_message = $"Question: {question}\n\nSchema:\n{schema_slice}";

        var request_body = new
        {
            model = _model,
            max_tokens = 2048,
            system = system_prompt,
            tools = new[] { tool_definition },
            tool_choice = new { type = "any" },
            messages = new[]
            {
                new { role = "user", content = user_message }
            }
        };

        var json = JsonSerializer.Serialize(request_body, new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower
        });

        var result = await LlmHttpRetry.PostAsync(_http, ANTHROPIC_API_URL, json, retry_window, true, ct, DEPENDENCY, _log);
        try
        {
            return ParseToolUseResponse(result.body).Validate();
        }
        catch (Exception ex)
        {
            // The caller makes one log entry for the failure. The exception keeps the parse error.
            throw result.ParseFailure(ex);
        }
    }

    private static SqlDecision ParseToolUseResponse(string response_json)
    {
        using var doc = JsonDocument.Parse(response_json);
        var root = doc.RootElement;

        foreach (var block in root.GetProperty("content").EnumerateArray())
        {
            if (block.GetProperty("type").GetString() != "tool_use" ||
                block.GetProperty("name").GetString() != "generate_sql") continue;

            var input = block.GetProperty("input");

            var refused = input.GetProperty("refused").GetBoolean();
            var sql = input.GetProperty("sql").GetString() ?? "";
            var plan = input.GetProperty("plan").GetString() ?? "";
            var refusal_reason = input.GetProperty("refusal_reason").GetString() ?? "";

            return new SqlDecision(
                refused: refused,
                sql: sql,
                refusal_reason: refusal_reason,
                plan_text: plan
            );
        }

        // No tool_use block: the model returned an unexpected shape. This is a
        // FAILURE (surfaced as an error by the caller), not a model refusal.
        throw new InvalidOperationException("Model response contained no tool_use block.");
    }
}
