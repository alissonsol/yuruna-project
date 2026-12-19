// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 429a070d-fc5a-4eb1-99e5-a4470c8110b5
// The orchestrator uses this interface to get SQL from a generator.
// See https://yuruna.link/4286c679-0007

namespace TextToSqlUi.Services;

public interface ISqlGenerator
{
    Task<SqlDecision> GenerateSqlAsync(string question, string schemaSlice, CancellationToken ct = default);
}

public sealed record SqlDecision(
    bool Refused,
    string? Sql,
    string? RefusalReason,
    string? PlanText        // plan for the timeline
)
{
    public SqlDecision Validate()
    {
        if (Refused ? string.IsNullOrWhiteSpace(RefusalReason) || !string.IsNullOrWhiteSpace(Sql)
                    : string.IsNullOrWhiteSpace(Sql) || !string.IsNullOrWhiteSpace(RefusalReason))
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
    string Dependency,           // logical service name, for example "anthropic"
    string? Host,                // host[:port] only, without credentials, path, or query
    LlmFailureKind LastErrorKind,
    int Attempts,                // requests started, including one the budget cut off
    TimeSpan Elapsed,
    int? LastStatusCode,         // HTTP status of the last response, or null for no response
    bool BudgetExpired)          // false if the call failed before the retry budget expired
{
    // Messages and logs use the same token in all locales. HTTP 429 from a model service gives rate-limit.
    public string LastErrorText
    {
        get
        {
            var token = LastErrorKind switch
            {
                LlmFailureKind.Timeout => "timeout",
                LlmFailureKind.Transport => "transport",
                LlmFailureKind.HttpStatus => "http-status",
                LlmFailureKind.RateLimitExceeded => "rate-limit",
                LlmFailureKind.Canceled => "canceled",
                _ => "parse",
            };
            return LastStatusCode is { } status ? $"{token} {status}" : token;
        }
    }
}

// The client returns a SqlDecision for a model refusal.
// It throws an exception for a transport, HTTP, or parse error.
// The orchestrator records the failed step and the run error for monitoring.
// After a model request, Failure gives the data and InnerException gives the last error.
public sealed class LlmClientException : Exception
{
    public LlmClientException(string message) : base(message) { }
    public LlmClientException(string message, Exception inner) : base(message, inner) { }
    public LlmClientException(string message, LlmFailure failure, Exception? inner = null) : base(message, inner) => Failure = failure;

    public LlmFailure? Failure { get; }
}
