// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42a675db-3ca2-4a07-b45f-5bbf91f3ca4d
// This SQL generator uses a local Ollama server.
// See https://yuruna.link/4286c679-0007

using System.Text;
using System.Text.Json;

namespace TextToSqlUi.Services;

public sealed class OllamaLlmClient : ISqlGenerator, IDisposable
{
    private readonly HttpClient _http;
    private readonly ILogger<OllamaLlmClient> _log;
    private readonly string _model;
    private readonly string _base_url;

    private const string DEFAULT_BASE_URL = "http://127.0.0.1:11434";
    private const string DEFAULT_MODEL = "localcoder";
    private const string DEPENDENCY = "ollama";

    // Local generation is slower than a hosted API and the first call also pays
    // a model load. Give each request a generous per-call ceiling and bound the
    // transient-failure retry with a wider window than the Claude client.
    private static readonly TimeSpan http_timeout = TimeSpan.FromSeconds(180);
    private static readonly TimeSpan retry_window = TimeSpan.FromSeconds(240);

    // The prompts for Ollama and Claude have the same SQL rules.
    // The Ollama JSON format controls the syntax of the response.
    // The prompt gives the necessary keys. Claude uses a tool schema for this function.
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

Respond with ONLY a single JSON object -- no markdown fences, no prose before or
after -- with EXACTLY these keys:
  ""plan"":           string, your step-by-step reasoning (shown in the UI timeline).
  ""sql"":            string, the raw SELECT SQL with no markdown fences. Empty string if refused.
  ""refused"":        boolean, true if the question cannot be safely answered.
  ""refusal_reason"": string, human-readable reason for refusal. Empty string if not refused.
".Trim();

    public OllamaLlmClient(ILogger<OllamaLlmClient> log, string? base_url = null, string? model = null)
    {
        _log = log;
        _base_url = (base_url ?? DEFAULT_BASE_URL).TrimEnd('/');
        _model = model ?? DEFAULT_MODEL;
        _http = new HttpClient { Timeout = http_timeout };
    }

    public void Dispose() => _http.Dispose();

    public async Task<SqlDecision> GenerateSqlAsync(
        string question, string schema_slice, CancellationToken ct = default)
    {
        var user_message = $"Question: {question}\n\nSchema:\n{schema_slice}";

        // With stream=false, /api/chat returns one JSON object.
        // The format="json" option keeps message.content in JSON format.
        var request_body = new
        {
            model = _model,
            stream = false,
            format = "json",
            options = new { temperature = 0.0 },
            messages = new[]
            {
                new { role = "system", content = system_prompt },
                new { role = "user", content = user_message }
            }
        };

        var json = JsonSerializer.Serialize(request_body);
        var url = $"{_base_url}/api/chat";

        var result = await LlmHttpRetry.PostAsync(_http, url, json, retry_window, false, ct, DEPENDENCY, _log);
        try
        {
            return ParseChatResponse(result.body).Validate();
        }
        catch (Exception ex)
        {
            // The caller makes one log entry for the failure. The exception keeps the parse error.
            throw result.ParseFailure(ex);
        }
    }

    private static SqlDecision ParseChatResponse(string response_json)
    {
        using var envelope = JsonDocument.Parse(response_json);

        if (!envelope.RootElement.TryGetProperty("message", out var message) ||
            !message.TryGetProperty("content", out var content_element))
        {
            throw new InvalidOperationException("Ollama response contained no message.content.");
        }

        var content = content_element.GetString();
        if (string.IsNullOrWhiteSpace(content))
        {
            throw new InvalidOperationException("Ollama message.content was empty.");
        }

        using var inner = JsonDocument.Parse(content);
        var root = inner.RootElement;

        var refused = root.GetProperty("refused").GetBoolean();
        var sql = root.GetProperty("sql").GetString() ?? "";
        var plan = root.GetProperty("plan").GetString() ?? "";
        var refusal_reason = root.GetProperty("refusal_reason").GetString() ?? "";

        return new SqlDecision(
            refused: refused,
            sql: sql,
            refusal_reason: refusal_reason,
            plan_text: plan
        );
    }
}
