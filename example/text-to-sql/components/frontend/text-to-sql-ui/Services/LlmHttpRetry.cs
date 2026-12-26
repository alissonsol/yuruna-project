// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 420d9e47-e67e-4b50-aa86-813db9cb79c5
using System.Diagnostics;
using System.Text;

namespace TextToSqlUi.Services;

// A model call that eventually succeeded, with what it cost to get the answer.
internal sealed record LlmHttpResult(string body, string dependency, string? host, int attempts, TimeSpan elapsed)
{
    // A response that arrived but could not be used keeps the cost of obtaining it.
    internal LlmClientException ParseFailure(Exception inner) =>
        new(ServiceMessages.Get("ParseError", inner.Message),
            new LlmFailure(dependency, host, LlmFailureKind.Parse, attempts, elapsed, null, false), inner);
}

internal static class LlmHttpRetry
{
    // The caller gives the service name. Logs and errors can include this name and the host.
    // They must not include credentials or the URL query. A cancellation by the caller causes OperationCanceledException.
    // If the retry budget expires, the client throws LlmClientException.
    internal static async Task<LlmHttpResult> PostAsync(HttpClient http, string url, string json,
        TimeSpan budget, bool retry_rate_limit, CancellationToken ct,
        string dependency = "llm", ILogger? log = null)
    {
        var watch = Stopwatch.StartNew();
        var host = HostOf(url);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(budget);
        var token = deadline.Token;
        var attempt = 0;
        // If the retry budget expires during a request, keep the last service or network error.
        // This error can identify the cause of the failure.
        LlmFailureKind? last_kind = null;
        int? last_status = null;
        Exception? last_error = null;

        LlmFailure Snapshot(LlmFailureKind kind, bool budget_expired) =>
            new(dependency, host, kind, attempt, watch.Elapsed, last_status, budget_expired);
        void Record(LlmFailureKind kind, Exception error, int? status = null)
        {
            last_kind = kind;
            last_status = status;
            last_error = error;
        }

        try
        {
            while (true)
            {
                token.ThrowIfCancellationRequested();
                attempt++;
                try
                {
                    using var content = new StringContent(json, Encoding.UTF8, "application/json");
                    using var response = await http.PostAsync(url, content, token);
                    var body = await response.Content.ReadAsStringAsync(token);
                    if (response.IsSuccessStatusCode) return new LlmHttpResult(body, dependency, host, attempt, watch.Elapsed);
                    var status = (int)response.StatusCode;
                    Record(status == 429 ? LlmFailureKind.RateLimitExceeded : LlmFailureKind.HttpStatus,
                        new HttpRequestException($"HTTP {status} ({response.ReasonPhrase}) from {dependency}", null, response.StatusCode),
                        status);
                    if (!(status >= 500 && status <= 599 || retry_rate_limit && status == 429))
                        throw new LlmClientException(status == 429
                            ? ServiceMessages.Get("RateLimitExceeded", status, response.ReasonPhrase)
                            : ServiceMessages.Get("ApiError", status, response.ReasonPhrase),
                            Snapshot(last_kind!.Value, false), last_error);
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
                catch (HttpRequestException ex) { Record(LlmFailureKind.Transport, ex); }
                catch (IOException ex) { Record(LlmFailureKind.Transport, ex); }
                catch (OperationCanceledException ex) { Record(LlmFailureKind.Timeout, ex); } // The timeout for one request does not reset the retry budget.
                var delay_ms = Math.Min(8000, 250 * (1 << Math.Min(attempt - 1, 5))) + Random.Shared.Next(250);
                log?.LogWarning(
                    "{Dependency} attempt {Attempt} failed ({LastError}: {Error}); retrying in {DelayMs} ms ({ElapsedMs} of {BudgetMs} ms used).",
                    dependency, attempt, Snapshot(last_kind!.Value, false).last_error_text,
                    $"{last_error!.GetType().Name}: {last_error.Message}", delay_ms, watch.ElapsedMilliseconds, (long)budget.TotalMilliseconds);
                await Task.Delay(delay_ms, token);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (OperationCanceledException ex)
        {
            var failure = Snapshot(last_kind ?? LlmFailureKind.Canceled, true);
            throw new LlmClientException(
                ServiceMessages.Get("RetryDeadline", failure.attempts, (long)failure.elapsed.TotalMilliseconds,
                    failure.last_error_text, failure.dependency),
                failure, last_error ?? ex);
        }
    }

    // Host and port only: a configured URL may carry credentials or a query, which must never reach a log or an error.
    internal static string? HostOf(string url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Host.Length > 0
            ? (uri.IsDefaultPort ? uri.Host : $"{uri.Host}:{uri.Port}")
            : null;
}
