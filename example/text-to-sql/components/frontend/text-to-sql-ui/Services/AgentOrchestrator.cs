// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42d034d7-a14d-4727-8aef-4b8b80e773e2
// The orchestrator plans the steps for the SQL agent and controls retries.
// See https://yuruna.link/4286c679-0007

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
    private readonly int _timeout_ms;
    private readonly bool _enable_explain_gate;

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
        _timeout_ms = AgentSettings.StatementTimeout(cfg);
        // The EXPLAIN cardinality check is on by default.
        // If the operator disables the check, the timeline shows this decision.
        _enable_explain_gate = AgentSettings.Read(cfg, "agent:enable_explain_gate", "Agent:EnableExplainGate", true);
    }

    public async Task<AgentRun> RunAsync(string question, CancellationToken ct = default)
    {
        var run = new AgentRun(question);

        // --- REGION: Schema retrieval
        var sw_schema = Stopwatch.StartNew();
        SchemaRetrievalResult retrieval;
        try
        {
            retrieval = await _catalog.GetRelevantSchemaAsync(question, k: 6, ct: ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (Exception ex)
        {
            run.steps.Add(Step.Fail("Schema retrieval", sw_schema, ex.Message));
            run.Complete(error: "Schema retrieval failed.");
            return run;
        }
        run.steps.Add(Step.Ok("Schema retrieval", sw_schema,
            $"Picked {retrieval.tables.Count} tables (FK-expanded). " +
            $"Schema slice ~ {retrieval.formatted_prompt.Length} chars."));
        run.schema_slice = retrieval.formatted_prompt;

        // --- REGION: SQL generation
        var sw_gen = Stopwatch.StartNew();
        SqlDecision decision;
        try
        {
            decision = (await _generator.GenerateSqlAsync(question, retrieval.formatted_prompt, ct)).Validate();
        }
        catch (LlmClientException ex)
        {
            // The client has completed its retries. A transport, HTTP, or parse error makes the step fail.
            // A model refusal has a different status. The run and log keep the failure data.
            // The log also includes the last exception for analysis.
            LogLlmFailure(ex);
            run.steps.Add(Step.Fail("SQL generation", sw_gen, ex.Message));
            run.Complete(error: "SQL generation failed (LLM/API error).", failure: ex.failure);
            return run;
        }
        if (decision.refused)
        {
            run.steps.Add(Step.Refused("SQL generation", sw_gen, decision.refusal_reason ?? "unknown"));
            run.Complete(refusal: decision.refusal_reason);
            return run;
        }
        run.plan_text = decision.plan_text;
        run.steps.Add(Step.Ok("SQL generation", sw_gen, "Draft SQL produced."));
        var draft_sql = decision.sql!.Trim();

        // --- REGION: Static validation
        var sw_static = Stopwatch.StartNew();
        var st = _validator.ValidateStaticSql(draft_sql);
        if (!st.allowed)
        {
            run.steps.Add(Step.Refused("Static validation", sw_static, st.reason ?? "rejected"));
            run.Complete(refusal: st.reason);
            return run;
        }
        var safe_sql = st.safe_sql!;
        run.steps.Add(Step.Ok("Static validation", sw_static,
            safe_sql != draft_sql ? "Static validation passed. Applied result row limit." : "Static validation passed."));
        run.safe_sql = safe_sql;

        // --- REGION: EXPLAIN cardinality check
        var sw_exp = Stopwatch.StartNew();
        if (!_enable_explain_gate)
        {
            _log.LogWarning("The agent skipped the EXPLAIN cardinality check (agent:enable_explain_gate=false).");
            run.steps.Add(Step.Ok("EXPLAIN cardinality check", sw_exp,
                "The agent skipped this check (agent:enable_explain_gate=false)."));
        }
        else
        {
            var gate = await _validator.CheckCardinalityAsync(safe_sql, ct);
            if (gate.parse_failed)
            {
                run.steps.Add(Step.Fail("EXPLAIN cardinality check", sw_exp, gate.reason ?? "parse failed"));
                run.Complete(error: $"PostgreSQL rejected the SQL: {gate.reason}");
                return run;
            }
            if (!gate.allowed)
            {
                run.steps.Add(Step.Refused("EXPLAIN cardinality check", sw_exp, gate.reason ?? "estimated row threshold exceeded"));
                run.Complete(refusal: gate.reason);
                return run;
            }
            run.steps.Add(Step.Ok("EXPLAIN cardinality check", sw_exp, $"Estimated rows ~ {gate.estimated_row_count:N0}. Allowed."));
        }

        // --- REGION: Query execution
        var sw_exec = Stopwatch.StartNew();
        try
        {
            await using var conn = await _ds.OpenConnectionAsync(ct);
            await using var tx   = await conn.BeginTransactionAsync(ct);

            await using (var s = new NpgsqlCommand($"SET LOCAL statement_timeout = {_timeout_ms};", conn, tx))
                await s.ExecuteNonQueryAsync(ct);

            await using var cmd = new NpgsqlCommand(safe_sql, conn, tx);
            await using var rdr = await cmd.ExecuteReaderAsync(ct);

            var columns = new List<string>();
            for (int i = 0; i < rdr.FieldCount; i++) columns.Add(rdr.GetName(i));
            run.result_columns = columns;

            run.result_rows.AddRange(await SqlResultReader.ReadRowsAsync(rdr, _validator.max_rows, ct));
            await rdr.DisposeAsync();
            await tx.RollbackAsync(ct);

            run.steps.Add(Step.Ok("Query execution", sw_exec,
                $"{run.result_rows.Count} rows in {sw_exec.ElapsedMilliseconds} ms."));
            run.Complete();
        }
        catch (PostgresException pex) when (pex.SqlState == "57014")  // statement_timeout
        {
            run.steps.Add(Step.Refused("Query execution", sw_exec, $"Statement timeout at {_timeout_ms} ms."));
            run.Complete(refusal:
                "The generated query exceeded the statement timeout. " +
                "Mitigations: add a date filter, request a smaller LIMIT, or try a materialized view.");
        }
        catch (Exception exec_ex)
        {
            run.steps.Add(Step.Fail("Query execution", sw_exec, exec_ex.Message));
            run.Complete(error: exec_ex.Message);
        }
        return run;
    }

    private void LogLlmFailure(LlmClientException ex)
    {
        if (ex.failure is { } f)
            _log.LogError(ex,
                "SQL generation failed: dependency {Dependency} ({Host}), last error {LastError}, {Attempts} attempt(s) in {ElapsedMs} ms, budget expired {BudgetExpired}.",
                f.dependency, f.host, f.last_error_text, f.attempts, (long)f.elapsed.TotalMilliseconds, f.budget_expired);
        else
            _log.LogError(ex, "SQL generation failed before any model call completed.");
    }
}

// --- REGION: Run and step records
public sealed class AgentRun
{
    public string question  { get; }
    public string? plan_text { get; internal set; }
    public string? schema_slice { get; internal set; }
    public string? safe_sql  { get; internal set; }
    public List<Step> steps { get; } = new();
    public List<string> result_columns { get; internal set; } = new();
    public List<object?[]> result_rows  { get; } = new();
    public bool   succeeded { get; private set; }
    public string? refusal_reason { get; private set; }
    public string? error    { get; private set; }
    // If a model request fails, this field gives the cause of the error.
    public LlmFailure? failure { get; private set; }
    public long total_ms     { get; private set; }

    public AgentRun(string q) { question = q; }

    internal void Complete(string? refusal = null, string? error = null, LlmFailure? failure = null)
    {
        refusal_reason = refusal;
        this.error = error;
        this.failure = failure;
        succeeded = refusal is null && error is null;
        total_ms = steps.Sum(s => s.elapsed_ms);
    }
}

public sealed record Step(string name, string status, long elapsed_ms, string note)
{
    internal static Step Ok      (string name, Stopwatch sw, string note) => new(name, "ok",      sw.ElapsedMilliseconds, note);
    internal static Step Refused (string name, Stopwatch sw, string note) => new(name, "refused", sw.ElapsedMilliseconds, note);
    internal static Step Fail    (string name, Stopwatch sw, string note) => new(name, "fail",    sw.ElapsedMilliseconds, note);
}
