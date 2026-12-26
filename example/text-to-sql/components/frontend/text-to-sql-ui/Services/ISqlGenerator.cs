// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 429a070d-fc5a-4eb1-99e5-a4470c8110b5
// The orchestrator uses this interface to get SQL from a generator.
// See https://yuruna.link/4286c679-0007

namespace TextToSqlUi.Services;

public interface ISqlGenerator
{
    Task<SqlDecision> GenerateSqlAsync(string question, string schema_slice, CancellationToken ct = default);
}

public sealed record SqlDecision(
    bool refused,
    string? sql,
    string? refusal_reason,
    string? plan_text        // plan for the timeline
)
{
    public SqlDecision Validate()
    {
        if (refused ? string.IsNullOrWhiteSpace(refusal_reason) || !string.IsNullOrWhiteSpace(sql)
                    : string.IsNullOrWhiteSpace(sql) || !string.IsNullOrWhiteSpace(refusal_reason))
            throw new LlmClientException(ServiceMessages.Get("InvalidDecision"));
        return this;
    }
}

// Parse identifies a response that the client cannot use.
// If the retry budget expires before a response, the client reports Canceled.
// If the caller cancels a request, the client throws OperationCanceledException.
public enum LlmFailureKind { Timeout, Transport, HttpStatus, RateLimitExceeded, Canceled, Parse }

// The log, timeline, and telemetry use the same failure data.
// They do not have to parse the message.
public sealed record LlmFailure(
    string dependency,           // logical service name, for example "anthropic"
    string? host,                // host[:port] only, without credentials, path, or query
    LlmFailureKind last_error_kind,
    int attempts,                // requests started, including one the budget cut off
    TimeSpan elapsed,
    int? last_status_code,         // HTTP status of the last response, or null for no response
    bool budget_expired)          // false if the call failed before the retry budget expired
{
    // Messages and logs use the same token in all locales. HTTP 429 from a model service gives rate-limit.
    public string last_error_text
    {
        get
        {
            var token = last_error_kind switch
            {
                LlmFailureKind.Timeout => "timeout",
                LlmFailureKind.Transport => "transport",
                LlmFailureKind.HttpStatus => "http-status",
                LlmFailureKind.RateLimitExceeded => "rate-limit",
                LlmFailureKind.Canceled => "canceled",
                _ => "parse",
            };
            return last_status_code is { } status ? $"{token} {status}" : token;
        }
    }
}

// The client returns a SqlDecision for a model refusal.
// It throws an exception for a transport, HTTP, or parse error.
// The orchestrator records the failed step and the run error for monitoring.
// After a model request, failure gives the data and InnerException gives the last error.
public sealed class LlmClientException : Exception
{
    public LlmClientException(string message) : base(message) { }
    public LlmClientException(string message, Exception inner) : base(message, inner) { }
    public LlmClientException(string message, LlmFailure failure, Exception? inner = null) : base(message, inner) => this.failure = failure;

    public LlmFailure? failure { get; }
}
