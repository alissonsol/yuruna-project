// LICENSEURI https://yuruna.link/license
// Copyright (c) 2026 by Alisson Sol et al.
// GUID: 42e90987-ddde-4ee0-9a6e-39306e095015
using System.Diagnostics;
using System.Net;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.Logging.Abstractions;
using Npgsql;
using TextToSqlUi.Services;

var assertions = 0;
void Check(bool value, string message) { assertions++; if (!value) throw new Exception(message); }
if (args.Contains("--schema-index"))
{
    await using var ds = NpgsqlDataSource.Create("Host=127.0.0.1;Port=1;Username=fixture;Database=fixture");
    var catalog = new SchemaCatalog(ds, NullLogger<SchemaCatalog>.Instance);
    var tables = Enumerable.Range(0, 2000).Select(i => new TableInfo("table" + i, "")).ToList();
    tables[0].fk_out.Add(("table1999", "id->table1999.id"));
    tables[0].fk_out.Add(("table1999", "other->table1999.id"));
    foreach (var table in tables) table.FreezeSearchBlob();
    typeof(SchemaCatalog).GetField("_cache", BindingFlags.NonPublic | BindingFlags.Instance)!.SetValue(catalog, Task.FromResult<IReadOnlyList<TableInfo>>(tables));
    var first = await catalog.GetRelevantSchemaAsync("table0", 1);
    var second = await catalog.GetRelevantSchemaAsync("table0", 1);
    Check(first.tables.Select(t => t.name).SequenceEqual(new[] { "table0", "table1999" }), "FK expansion changed order or duplication");
    Check(first.formatted_prompt == second.formatted_prompt, "Cached lookup changed schema text");
    Console.WriteLine($"Schema index: {assertions} assertions passed on 2000 tables.");
    return;
}
foreach (var sql in new string?[] { null, "", "   " })
{
    foreach (var type in new[] { typeof(ClaudeLlmClient), typeof(OllamaLlmClient) })
    {
        var input = new { refused = false, sql, plan = "test", refusal_reason = "" };
        var payload = type == typeof(ClaudeLlmClient)
            ? JsonSerializer.Serialize(new { content = new[] { new { type = "tool_use", name = "generate_sql", input } } })
            : JsonSerializer.Serialize(new { message = new { content = JsonSerializer.Serialize(input) } });
        var method = type.GetMethod(type == typeof(ClaudeLlmClient) ? "ParseToolUseResponse" : "ParseChatResponse", BindingFlags.NonPublic | BindingFlags.Static)!;
        try { ((SqlDecision)method.Invoke(null, new object[] { payload })!).Validate(); Check(false, "Invalid SQL accepted"); }
        catch (LlmClientException) { assertions++; }
        catch (TargetInvocationException e) when (e.InnerException is LlmClientException) { assertions++; }
    }
}
Check(new SqlDecision(false, "SELECT 1", null, "test").Validate().sql == "SELECT 1", "Valid decision");
Check(new SqlDecision(true, null, "Not supported", "test").Validate().refused, "Valid refusal");
try { new SqlDecision(true, "SELECT 1", "No", "").Validate(); Check(false, "Contradictory refusal"); }
catch (LlmClientException) { assertions++; }
Check(SqlValidator.GetMaxEstimatedRowCount("[{\"Plan\":{\"Plan Rows\":200,\"Plans\":[{\"Plan Rows\":5000000}]}}]") == 5000000, "Child estimate must not be hidden by LIMIT");
foreach (var bad in new[] { "[]", "{}", "[{\"Plan\":{}}]", "[{\"Plan\":{\"Plan Rows\":-1}}]" })
{
    try { SqlValidator.GetMaxEstimatedRowCount(bad); Check(false, "Malformed plan accepted"); }
    catch (JsonException) { assertions++; }
}
foreach (var mode in new[] { "hung", "retry" })
{
    using var handler = new FixtureHandler(mode);
    using var http = new HttpClient(handler);
    var watch = Stopwatch.StartNew();
    LlmClientException? expired = null;
    try { await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromMilliseconds(80), true, default, "fixture-llm"); Check(false, "Deadline ignored"); }
    catch (LlmClientException ex) { assertions++; expired = ex; }
    Check(watch.Elapsed < TimeSpan.FromSeconds(1), "Total retry budget exceeded");
    Check(handler.calls == 1, "Request started after budget");
    Check(mode != "retry" || handler.content!.disposed, "Response body not disposed");
    // The failure keeps what the loop learned instead of reporting only a deadline.
    var expiry = expired!.failure!;
    Check(expiry is { budget_expired: true, dependency: "fixture-llm", host: "fixture", attempts: 1 }, "Budget expiry lost its identity");
    Check(expiry.elapsed >= TimeSpan.FromMilliseconds(60), "Elapsed time not recorded");
    if (mode == "hung")
        Check(expiry.last_error_kind == LlmFailureKind.Canceled && expiry.last_status_code is null && expired.InnerException is OperationCanceledException,
            "A first attempt cut off by the budget must report canceled");
    else
        Check(expiry.last_error_kind == LlmFailureKind.HttpStatus && expiry.last_status_code == 503 &&
            expired.InnerException is HttpRequestException { StatusCode: HttpStatusCode.ServiceUnavailable },
            "The last HTTP status must survive the deadline");
    Check(expired.Message.Contains("fixture-llm") && expired.Message.Contains(expiry.last_error_text), "The message must name the dependency and the last error");
}
// Some errors stop retries immediately. The failure keeps the HTTP status.
// It must not include credentials or the URL query.
foreach (var (mode, retry_rate_limit, kind, status, spends_budget) in new[]
{
    ("bad-request", true, LlmFailureKind.HttpStatus, 400, false),
    ("rate-limit", false, LlmFailureKind.RateLimitExceeded, 429, false),
    ("rate-limit", true, LlmFailureKind.RateLimitExceeded, 429, true),
})
{
    using var handler = new FixtureHandler(mode);
    using var http = new HttpClient(handler);
    var watch = Stopwatch.StartNew();
    LlmClientException? raised = null;
    try
    {
        await LlmHttpRetry.PostAsync(http, "http://user:secret@fixture:8443/v1?key=querysecret", "{}",
            spends_budget ? TimeSpan.FromMilliseconds(80) : TimeSpan.FromSeconds(5), retry_rate_limit, default, "fixture-llm");
        Check(false, $"{mode} accepted");
    }
    catch (LlmClientException ex) { assertions++; raised = ex; }
    var failure = raised!.failure!;
    Check(failure.last_error_kind == kind && failure.last_status_code == status && failure.budget_expired == spends_budget && failure.host == "fixture:8443",
        $"{mode} lost its kind, status or host");
    Check(raised.InnerException is HttpRequestException { StatusCode: var seen } && (int?)seen == status, $"{mode} lost its inner exception");
    if (!spends_budget)
    {
        Check(failure.attempts == 1 && handler.calls == 1 && watch.Elapsed < TimeSpan.FromSeconds(2), $"{mode} was retried");
        Check(raised.Message.Contains(status.ToString()), $"{mode} message lost the status");
        var label = status == 429 ? "The request rate was too high (rate-limit)." : "HTTP error";
        var code = status == 429 ? "rate-limit" : "http-status";
        Check(raised.Message.Contains(label) && failure.last_error_text == $"{code} {status}",
            $"{mode} must give the operator a clear message and keep the diagnostic code");
    }
    var text = raised + failure.ToString();
    Check(!text.Contains("secret") && !text.Contains("querysecret"), $"{mode} leaked URL credentials");
}
using (var handler = new FixtureHandler("transport"))
using (var http = new HttpClient(handler))
{
    LlmClientException? raised = null;
    try { await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromMilliseconds(80), true, default, "fixture-llm"); Check(false, "Transport failure accepted"); }
    catch (LlmClientException ex) { assertions++; raised = ex; }
    Check(raised!.failure is { last_error_kind: LlmFailureKind.Transport, last_status_code: null, budget_expired: true, attempts: 1 } &&
        raised.InnerException is HttpRequestException { Message: "fixture connection refused" }, "A transport failure must survive the deadline with its exception");
}
using (var http = new HttpClient(new FixtureHandler("hung")) { Timeout = TimeSpan.FromMilliseconds(30) })
{
    var watch = Stopwatch.StartNew();
    LlmClientException? raised = null;
    try { await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromMilliseconds(700), true, default, "fixture-llm"); Check(false, "Timeouts accepted"); }
    catch (LlmClientException ex) { assertions++; raised = ex; }
    Check(raised!.failure is { last_error_kind: LlmFailureKind.Timeout, budget_expired: true } failure && failure.attempts >= 1 &&
        raised.InnerException is OperationCanceledException, "A per-request timeout must be reported as one, not as the budget");
    Check(watch.Elapsed < TimeSpan.FromSeconds(3), "Timeouts overran the budget");
}
// Intermediate failures are logged, not swallowed, and a call that recovers reports what recovery cost.
using (var handler = new FixtureHandler("flaky"))
using (var http = new HttpClient(handler))
{
    var log = new CapturingLogger();
    var recovered = await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromSeconds(10), true, default, "fixture-llm", log);
    Check(recovered is { attempts: 3, dependency: "fixture-llm", host: "fixture" } && recovered.body.Contains("recovered") && recovered.elapsed > TimeSpan.Zero, "A recovered call must report its attempts");
    var warnings = log.entries.Where(e => e.level == LogLevel.Warning).ToList();
    Check(warnings.Count == 2, "Each failed attempt must be logged");
    Check(warnings.Select(w => w.state["Attempt"]).SequenceEqual(new object?[] { 1, 2 }) &&
        warnings.All(w => (string?)w.state["Dependency"] == "fixture-llm" && ((string?)w.state["LastError"])!.StartsWith("http-status 503")),
        "Attempt log entries lost their dependency or last error");
}
using (var http = new HttpClient(new FixtureHandler("retry")))
using (var cancel = new CancellationTokenSource(100))
{
    try { await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromSeconds(5), true, cancel.Token); Check(false, "Cancellation during backoff lost"); }
    catch (OperationCanceledException) when (cancel.IsCancellationRequested) { assertions++; }
}
using (var http = new HttpClient(new FixtureHandler("hung")))
using (var cancel = new CancellationTokenSource(20))
{
    try { await LlmHttpRetry.PostAsync(http, "http://fixture/", "{}", TimeSpan.FromSeconds(5), true, cancel.Token); Check(false, "Caller cancellation lost"); }
    catch (OperationCanceledException) when (cancel.IsCancellationRequested) { assertions++; }
}
var cfg = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> { ["Agent:ExplainRefuseRows"] = "1000" }).Build();
await using (var unavailable = NpgsqlDataSource.Create("Host=127.0.0.1;Port=1;Username=fixture;Database=fixture;Timeout=1"))
{
    // Both names must keep the priority of each configuration source.
    foreach (var (first_key, second_key) in new[] {
        ("agent:max_rows_returned", "Agent:MaxRowsReturned"),
        ("Agent:MaxRowsReturned", "agent:max_rows_returned")
    })
    {
        var settings = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?> { [first_key] = "200" })
            .AddInMemoryCollection(new Dictionary<string, string?> { [second_key] = "7" }).Build();
        var limited = new SqlValidator(unavailable, NullLogger<SqlValidator>.Instance, settings);
        Check(limited.max_rows == 7, $"The application did not use {second_key} from the last source.");
    }
    var same_source = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        { ["Agent:MaxRowsReturned"] = "9", ["agent:max_rows_returned"] = "4" }).Build();
    Check(new SqlValidator(unavailable, NullLogger<SqlValidator>.Instance, same_source).max_rows == 4,
        "The current name must have priority in one source.");
    var validator = new SqlValidator(unavailable, NullLogger<SqlValidator>.Instance, cfg);
    Check((await validator.CheckCardinalityAsync("SELECT 1")).parse_failed, "Connection error must become a gate failure");
    try { await validator.CheckCardinalityAsync("SELECT 1", new CancellationToken(true)); Check(false, "Canceled database operation accepted"); }
    catch (OperationCanceledException) { assertions++; }
    var catalog = new SchemaCatalog(unavailable, NullLogger<SchemaCatalog>.Instance);
    var first = catalog.GetAllAsync(); try { await first; } catch (NpgsqlException) { }
    var second = catalog.GetAllAsync(); try { await second; } catch (NpgsqlException) { }
    Check(!ReferenceEquals(first, second), "Failed cache reused");
}
var culture_before = System.Globalization.CultureInfo.CurrentUICulture;
foreach (var tag in new[] { "en-US", "pt-BR", "zh-CN", "he-IL" })
{
    System.Globalization.CultureInfo.CurrentUICulture = System.Globalization.CultureInfo.GetCultureInfo(tag);
    foreach (var key in new[] { "InvalidDecision", "RetryDeadline", "PlanMissing", "PlanRowsInvalid", "ApiError", "RateLimitExceeded", "ParseError" })
        Check(!string.IsNullOrWhiteSpace(ServiceMessages.Get(key, "503", "fixture", "timeout", "anthropic")), "Missing localized service message");
    if (tag != "en-US") Check(ServiceMessages.Get("InvalidDecision") != "The model response has an invalid decision about SQL or refusal.", "Translation fell back to English");
    // Every locale reports the attempts, elapsed time, last error and dependency the retry loop learned.
    var deadline = ServiceMessages.Get("RetryDeadline", 3, 90012, "http-status 503", "anthropic");
    Check(new[] { "3", "90012", "http-status 503", "anthropic" }.All(deadline.Contains), $"{tag} deadline message lost a detail");
}
System.Globalization.CultureInfo.CurrentUICulture = culture_before;
foreach (var client in new IDisposable[] { new ClaudeLlmClient("fixture", NullLogger<ClaudeLlmClient>.Instance), new OllamaLlmClient(NullLogger<OllamaLlmClient>.Instance) })
{
    var http = (HttpClient)client.GetType().GetField("_http", BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(client)!;
    client.Dispose();
    try { await http.GetAsync("http://127.0.0.1:1"); Check(false, "Owned client not disposed"); }
    catch (ObjectDisposedException) { assertions++; }
}
// A response that arrives but cannot be used reports what getting it cost, through the real clients.
foreach (var (client, dependency, host) in new (ISqlGenerator, string, string)[]
{
    (new ClaudeLlmClient("fixture-key", NullLogger<ClaudeLlmClient>.Instance), "anthropic", "api.anthropic.com"),
    (new OllamaLlmClient(NullLogger<OllamaLlmClient>.Instance, "http://user:secret@127.0.0.1:11434/?key=querysecret"), "ollama", "127.0.0.1:11434"),
})
{
    var field = client.GetType().GetField("_http", BindingFlags.NonPublic | BindingFlags.Instance)!;
    ((HttpClient)field.GetValue(client)!).Dispose();
    field.SetValue(client, new HttpClient(new FixtureHandler("garbage")));
    LlmClientException? raised = null;
    try { await client.GenerateSqlAsync("question", "schema"); Check(false, $"{dependency} accepted a garbage response"); }
    catch (LlmClientException ex) { assertions++; raised = ex; }
    Check(raised!.failure is { last_error_kind: LlmFailureKind.Parse, attempts: 1, budget_expired: false, last_status_code: null } failure &&
        failure.dependency == dependency && failure.host == host && raised.InnerException is not null, $"{dependency} parse failure lost its detail");
    var text = raised.ToString();
    Check(!text.Contains("fixture-key") && !text.Contains("secret"), $"{dependency} leaked a credential");
    ((IDisposable)client).Dispose();
}
// The orchestrator logs a failed model call once with everything it learned, keeps it on the run,
// and leaves a caller's cancellation alone.
{
    await using var ds = NpgsqlDataSource.Create("Host=127.0.0.1;Port=1;Username=fixture;Database=fixture;Timeout=1");
    var table = new TableInfo("customer", "");
    table.FreezeSearchBlob();
    var catalog = new SchemaCatalog(ds, NullLogger<SchemaCatalog>.Instance);
    typeof(SchemaCatalog).GetField("_cache", BindingFlags.NonPublic | BindingFlags.Instance)!
        .SetValue(catalog, Task.FromResult<IReadOnlyList<TableInfo>>(new[] { table }));
    var validator = new SqlValidator(ds, NullLogger<SqlValidator>.Instance, cfg);
    var failure = new LlmFailure("fixture-llm", "fixture:8443", LlmFailureKind.HttpStatus, 3, TimeSpan.FromMilliseconds(90012), 503, true);
    var inner = new HttpRequestException("HTTP 503 (Service Unavailable) from fixture-llm", null, HttpStatusCode.ServiceUnavailable);
    var log = new CapturingLogger<AgentOrchestrator>();
    var run = await new AgentOrchestrator(catalog, validator, new FailingLlm(new LlmClientException("deadline", failure, inner)), ds, log, cfg)
        .RunAsync("how many customers");
    Check(!run.succeeded && run.error is not null && run.failure == failure, "The run lost the structured failure");
    Check(run.steps[^1] is { name: "SQL generation", status: "fail", note: "deadline" }, "The timeline lost the failed step");
    var entry = log.entries.Single(e => e.level == LogLevel.Error);
    Check(entry.error is LlmClientException { InnerException: var seen } && ReferenceEquals(seen, inner), "The log lost the last inner exception");
    Check((string?)entry.state["Dependency"] == "fixture-llm" && (string?)entry.state["Host"] == "fixture:8443" && (string?)entry.state["LastError"] == "http-status 503" &&
        (int)entry.state["Attempts"]! == 3 && (long)entry.state["ElapsedMs"]! == 90012 && (bool)entry.state["BudgetExpired"]!, "The log lost a field of the failure");
    var untouched = log.entries.Count;
    using var source = new CancellationTokenSource();
    try { await new AgentOrchestrator(catalog, validator, new CancelingLlm(source), ds, log, cfg).RunAsync("how many customers", source.Token); Check(false, "Cancellation reported as a failed run"); }
    catch (OperationCanceledException) { assertions++; }
    Check(log.entries.Count == untouched, "Cancellation was logged as a failure");
}
// The connection string comes from the environment or the configuration.
// If the 2 sources have no value, the role password is the last source. The repository contains no credentials.
{
    const string ENVIRONMENTAL = "Host=env.fixture;Username=u;Database=d";
    const string CONFIGURED = "Host=cfg.fixture;Username=u;Database=d";
    Check(PostgresConnectionString.Resolve(ENVIRONMENTAL, CONFIGURED, "pw") == ENVIRONMENTAL, "The environment connection string must win");
    Check(PostgresConnectionString.Resolve(null, CONFIGURED, "pw") == CONFIGURED, "Configuration must beat the password alone");
    foreach (var blank in new string?[] { null, "", "   " })
    {
        Check(PostgresConnectionString.Resolve(blank, CONFIGURED, "pw") == CONFIGURED, "A blank environment value must count as unset");
        Check(new NpgsqlConnectionStringBuilder(PostgresConnectionString.Resolve(blank, blank, "pw")).Host == "localhost", "A blank configuration value must count as unset");
    }
    // The password alone selects the read-only agent role on localhost and survives any character in it, so a
    // password cannot add or replace connection keywords.
    foreach (var password in new[] { "plain", "semi;colon", "equals=sign", "it's", "say \"hi\"", "two words", " padded ", "a;b=c'd \"e\" f",
        "x;Host=elsewhere;Username=postgres", "Password=other", "100%\\{}" })
    {
        var parsed = new NpgsqlConnectionStringBuilder(PostgresConnectionString.Resolve(null, null, password));
        Check(parsed.Password == password && parsed.Host == "localhost" && parsed.Username == "yuruna_agent_ro" && parsed.Database == "yuruna_demo",
            $"A {password.Length}-character password changed the connection it was given to");
        await using var accepted = new NpgsqlDataSourceBuilder(PostgresConnectionString.Resolve(null, null, password)).Build();
        assertions++;
    }
    // With no source the failure names every option and holds no password-shaped text.
    foreach (var blank in new string?[] { null, "", "   " })
    {
        try { PostgresConnectionString.Resolve(blank, blank, blank); Check(false, "A connection with no source was accepted"); }
        catch (InvalidOperationException ex)
        {
            assertions++;
            Check(new[] { "TEXT2SQL_PG_CONN", "ConnectionStrings:Postgres", "TEXT2SQL_PG_PASSWORD" }.All(ex.Message.Contains), "The failure must name all three options");
            Check(!Regex.IsMatch(ex.Message, "(?i)password=|PASSWORD '"), "The failure must not hold a password");
        }
    }

    // The well-known demo password is built from two halves so that this file does not hold it either.
    var demo_password = "agent_demo_" + "password";
    static string SourceFolder([System.Runtime.CompilerServices.CallerFilePath] string path = "") => Path.GetDirectoryName(path)!;
    var example = Path.GetFullPath(Path.Combine(SourceFolder(), "..", ".."));
    var text_files = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { ".cs", ".json", ".yml", ".yaml", ".md", ".sh", ".sql", ".ps1", ".psm1", ".cshtml", ".resx", ".csproj", ".py" };
    var shipped = Directory.EnumerateFiles(example, "*", SearchOption.AllDirectories)
        .Where(file => !file.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar).Any(part => part is "bin" or "obj"))
        .Where(file => text_files.Contains(Path.GetExtension(file)) || Path.GetFileName(file) == "Dockerfile")
        .ToList();
    Check(shipped.Count > 20 && shipped.Any(file => Path.GetFileName(file) == "Program.cs" && file.Contains("text-to-sql-ui")),
        "The credential scan did not find the example; the layout changed");
    foreach (var file in shipped)
    {
        var text = File.ReadAllText(file);
        var name = Path.GetRelativePath(example, file);
        Check(!text.Contains(demo_password, StringComparison.OrdinalIgnoreCase), $"{name} carries the well-known demo password");
        // Only test fixtures can contain passwords in connection strings.
        var is_test = name.StartsWith("tests" + Path.DirectorySeparatorChar, StringComparison.Ordinal);
        Check(is_test || !Regex.IsMatch(text, @"(?i)\bPassword=[A-Za-z0-9_.~+/-]{3,}"), $"{name} carries a literal connection-string password");
    }
}
var database = Environment.GetEnvironmentVariable("SERVICE_CONTRACT_DATABASE");
if (!string.IsNullOrEmpty(database))
{
    await using var ds = NpgsqlDataSource.Create(database);
    var validator = new SqlValidator(ds, NullLogger<SqlValidator>.Instance, cfg);
    Check((await validator.CheckCardinalityAsync("SELECT g FROM generate_series(1,50000) g LIMIT 200")) is { allowed: false, parse_failed: false }, "Live LIMIT hides expensive input");
    Check((await validator.CheckCardinalityAsync("SELECT 1" )).allowed, "Cheap query refused");
    Check((await validator.CheckCardinalityAsync("SELECT * FROM missing_fixture_table")).parse_failed, "SQL error escaped");
    Check((await validator.CheckCardinalityAsync("SELECT 1")).allowed, "Failed transaction poisoned next request");
    var catalog = new SchemaCatalog(ds, NullLogger<SchemaCatalog>.Instance);
    var first = catalog.GetAllAsync(); var second = catalog.GetAllAsync();
    await Task.WhenAll(first, second);
    Check(ReferenceEquals(first, second) && ReferenceEquals(first, catalog.GetAllAsync()), "Concurrent/successful catalog not cached");
}
Console.WriteLine($"Service contracts: {assertions} assertions passed; live PostgreSQL: {!string.IsNullOrEmpty(database)}.");

sealed class TrackingContent : StringContent
{
    public bool disposed { get; private set; }
    public TrackingContent() : base("{}") { }
    protected override void Dispose(bool disposing) { disposed = true; base.Dispose(disposing); }
}
sealed class FixtureHandler(string mode) : HttpMessageHandler
{
    public int calls { get; private set; }
    public TrackingContent? content { get; private set; }
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        calls++;
        if (mode == "hung") await Task.Delay(Timeout.Infinite, ct);
        if (mode == "transport") throw new HttpRequestException("fixture connection refused");
        if (mode == "garbage") return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("not json") };
        if (mode == "flaky" && calls > 2) return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"note\":\"recovered\"}") };
        content = new TrackingContent();
        var status = mode switch
        {
            "bad-request" => HttpStatusCode.BadRequest,
            "rate-limit" => HttpStatusCode.TooManyRequests,
            _ => HttpStatusCode.ServiceUnavailable,
        };
        return new HttpResponseMessage(status) { Content = content };
    }
}
sealed class FailingLlm(Exception error) : ISqlGenerator
{
    public Task<SqlDecision> GenerateSqlAsync(string question, string schema_slice, CancellationToken ct = default) =>
        Task.FromException<SqlDecision>(error);
}
// Cancels the caller's token while "calling the model", as a user abandoning the request would.
sealed class CancelingLlm(CancellationTokenSource source) : ISqlGenerator
{
    public Task<SqlDecision> GenerateSqlAsync(string question, string schema_slice, CancellationToken ct = default)
    {
        source.Cancel();
        ct.ThrowIfCancellationRequested();
        throw new InvalidOperationException("The caller's token was not honored.");
    }
}
record LogEntry(LogLevel level, string message, Dictionary<string, object?> state, Exception? error);
class CapturingLogger : ILogger
{
    public List<LogEntry> entries { get; } = new();
    public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
    public bool IsEnabled(LogLevel log_level) => true;
    public void Log<TState>(LogLevel log_level, EventId event_id, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
    {
        var values = new Dictionary<string, object?>();
        if (state is IEnumerable<KeyValuePair<string, object?>> pairs) foreach (var pair in pairs) values[pair.Key] = pair.Value;
        entries.Add(new LogEntry(log_level, formatter(state, exception), values, exception));
    }
}
sealed class CapturingLogger<T> : CapturingLogger, ILogger<T> { }
