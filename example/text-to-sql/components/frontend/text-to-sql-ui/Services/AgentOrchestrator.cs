// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42d034d7-a14d-4727-8aef-4b8b80e773e2
// Planner + retry loop for the agent pipeline; step map in README service
// notes: https://yuruna.link/4286c679-0007

using System.Diagnostics;
using Npgsql;

namespace TextToSqlUi.Services;

public sealed class AgentOrchestrator
{
    private readonly SchemaCatalog _catalog;
    private readonly SqlValidator  _validator;
    private readonly ISqlGenerator _generator;
    private readonly NpgsqlDataSource _ds;
    private readonly ILogger<AgentOrchestrator> _log;
    private readonly int _timeoutMs;
    private readonly bool _enableExplainGate;

    public AgentOrchestrator(
        SchemaCatalog catalog,
        SqlValidator validator,
        ISqlGenerator generator,
        NpgsqlDataSource ds,
        ILogger<AgentOrchestrator> log,
        IConfiguration cfg)
    {
        _catalog   = catalog;
        _validator = validator;
        _generator = generator;
        _ds        = ds;
        _log       = log;
        _timeoutMs = cfg.GetValue("Agent:StatementTimeoutMs", 5000);
        // Defense-in-depth EXPLAIN cardinality check is on by default; an operator can
        // opt out via config, in which case the pipeline records that the gate
        // was bypassed so the timeline still shows the decision.
        _enableExplainGate = cfg.GetValue("Agent:EnableExplainGate", true);
    }

    public async Task<AgentRun> RunAsync(string question, CancellationToken ct = default)
    {
        var run = new AgentRun(question);

        // --- REGION: Schema retrieval
        var swSchema = Stopwatch.StartNew();
        SchemaRetrievalResult retrieval;
        try
        {
            retrieval = await _catalog.GetRelevantSchemaAsync(question, k: 6, ct: ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (Exception ex)
        {
            run.Steps.Add(Step.Fail("Schema retrieval", swSchema, ex.Message));
            run.Complete(error: "Schema retrieval failed.");
            return run;
        }
        run.Steps.Add(Step.Ok("Schema retrieval", swSchema,
            $"Picked {retrieval.Tables.Count} tables (FK-expanded). " +
            $"Schema slice ~ {retrieval.FormattedPrompt.Length} chars."));
        run.SchemaSlice = retrieval.FormattedPrompt;

        // --- REGION: SQL generation
        var swGen = Stopwatch.StartNew();
        SqlDecision decision;
        try
        {
            decision = (await _generator.GenerateSqlAsync(question, retrieval.FormattedPrompt, ct)).Validate();
        }
        catch (LlmClientException ex)
        {
            // A transport / HTTP / parse failure is an infrastructure ERROR, not
            // a model refusal -- render it as a failed step + run error so it is
            // distinguishable (and monitorable), and the client's own bounded
            // retry has already been exhausted. Everything the call learned (dependency,
            // last error, attempts, elapsed time, the last inner exception) goes to the log
            // and stays on the run, so a flaky dependency is told apart from a broken one.
            LogLlmFailure(ex);
            run.Steps.Add(Step.Fail("SQL generation", swGen, ex.Message));
            run.Complete(error: "SQL generation failed (LLM/API error).", failure: ex.Failure);
            return run;
        }
        if (decision.Refused)
        {
            run.Steps.Add(Step.Refused("SQL generation", swGen, decision.RefusalReason ?? "unknown"));
            run.Complete(refusal: decision.RefusalReason);
            return run;
        }
        run.PlanText = decision.PlanText;
        run.Steps.Add(Step.Ok("SQL generation", swGen, "Draft SQL produced."));
        var draftSql = decision.Sql!.Trim();

        // --- REGION: Static validation
        var swStatic = Stopwatch.StartNew();
        var st = _validator.ValidateStaticSql(draftSql);
        if (!st.Allowed)
        {
            run.Steps.Add(Step.Refused("Static validation", swStatic, st.Reason ?? "rejected"));
            run.Complete(refusal: st.Reason);
            return run;
        }
        var safeSql = st.SafeSql!;
        run.Steps.Add(Step.Ok("Static validation", swStatic,
            safeSql != draftSql ? "Static validation passed. Applied result row limit." : "Static validation passed."));
        run.SafeSql = safeSql;

        // --- REGION: EXPLAIN cardinality check
        var swExp = Stopwatch.StartNew();
        if (!_enableExplainGate)
        {
            _log.LogWarning("EXPLAIN cardinality check bypassed by Agent:EnableExplainGate=false.");
            run.Steps.Add(Step.Ok("EXPLAIN cardinality check", swExp,
                "Check bypassed (Agent:EnableExplainGate=false)."));
        }
        else
        {
            var gate = await _validator.CheckCardinalityAsync(safeSql, ct);
            if (gate.ParseFailed)
            {
                run.Steps.Add(Step.Fail("EXPLAIN cardinality check", swExp, gate.Reason ?? "parse failed"));
                run.Complete(error: $"PostgreSQL rejected the SQL: {gate.Reason}");
                return run;
            }
            if (!gate.Allowed)
            {
                run.Steps.Add(Step.Refused("EXPLAIN cardinality check", swExp, gate.Reason ?? "estimated row threshold exceeded"));
                run.Complete(refusal: gate.Reason);
                return run;
            }
            run.Steps.Add(Step.Ok("EXPLAIN cardinality check", swExp, $"Estimated rows ~ {gate.EstimatedRowCount:N0}. Allowed."));
        }

        // --- REGION: Query execution
        var swExec = Stopwatch.StartNew();
        try
        {
            await using var conn = await _ds.OpenConnectionAsync(ct);
            await using var tx   = await conn.BeginTransactionAsync(ct);

            await using (var s = new NpgsqlCommand($"SET LOCAL statement_timeout = {_timeoutMs};", conn, tx))
                await s.ExecuteNonQueryAsync(ct);

            await using var cmd = new NpgsqlCommand(safeSql, conn, tx);
            await using var rdr = await cmd.ExecuteReaderAsync(ct);

            var columns = new List<string>();
            for (int i = 0; i < rdr.FieldCount; i++) columns.Add(rdr.GetName(i));
            run.ResultColumns = columns;

            run.ResultRows.AddRange(await SqlResultReader.ReadRowsAsync(rdr, _validator.MaxRows, ct));
            await rdr.DisposeAsync();
            await tx.RollbackAsync(ct);

            run.Steps.Add(Step.Ok("Query execution", swExec,
                $"{run.ResultRows.Count} rows in {swExec.ElapsedMilliseconds} ms."));
            run.Complete();
        }
        catch (PostgresException pex) when (pex.SqlState == "57014")  // statement_timeout
        {
            run.Steps.Add(Step.Refused("Query execution", swExec, $"Statement timeout at {_timeoutMs} ms."));
            run.Complete(refusal:
                "The generated query exceeded the statement timeout. " +
                "Mitigations: add a date filter, request a smaller LIMIT, or try a materialized view.");
        }
        catch (Exception execEx)
        {
            run.Steps.Add(Step.Fail("Query execution", swExec, execEx.Message));
            run.Complete(error: execEx.Message);
        }
        return run;
    }

    private void LogLlmFailure(LlmClientException ex)
    {
        if (ex.Failure is { } f)
            _log.LogError(ex,
                "SQL generation failed: dependency {Dependency} ({Host}), last error {LastError}, {Attempts} attempt(s) in {ElapsedMs} ms, budget expired {BudgetExpired}.",
                f.Dependency, f.Host, f.LastErrorText, f.Attempts, (long)f.Elapsed.TotalMilliseconds, f.BudgetExpired);
        else
            _log.LogError(ex, "SQL generation failed before any model call completed.");
    }
}

// --- REGION: Run and step records
public sealed class AgentRun
{
    public string Question  { get; }
    public string? PlanText { get; internal set; }
    public string? SchemaSlice { get; internal set; }
    public string? SafeSql  { get; internal set; }
    public List<Step> Steps { get; } = new();
    public List<string> ResultColumns { get; internal set; } = new();
    public List<object?[]> ResultRows  { get; } = new();
    public bool   Succeeded { get; private set; }
    public string? RefusalReason { get; private set; }
    public string? Error    { get; private set; }
    // Set when the run failed in a model call: the structured cause behind Error.
    public LlmFailure? Failure { get; private set; }
    public long TotalMs     { get; private set; }

    public AgentRun(string q) { Question = q; }

    internal void Complete(string? refusal = null, string? error = null, LlmFailure? failure = null)
    {
        RefusalReason = refusal;
        Error = error;
        Failure = failure;
        Succeeded = refusal is null && error is null;
        TotalMs = Steps.Sum(s => s.ElapsedMs);
    }
}

public sealed record Step(string Name, string Status, long ElapsedMs, string Note)
{
    internal static Step Ok      (string name, Stopwatch sw, string note) => new(name, "ok",      sw.ElapsedMilliseconds, note);
    internal static Step Refused (string name, Stopwatch sw, string note) => new(name, "refused", sw.ElapsedMilliseconds, note);
    internal static Step Fail    (string name, Stopwatch sw, string note) => new(name, "fail",    sw.ElapsedMilliseconds, note);
}
