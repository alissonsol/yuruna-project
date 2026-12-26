// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42804b9e-d47b-493b-b54e-4a9023b2e796
// The SQL validator does static validation and the EXPLAIN cardinality check.
// See https://yuruna.link/4286c679-0007

using System.Text.Json;
using Npgsql;

namespace TextToSqlUi.Services;

internal static class AgentSettings
{
    // An environment variable with a previous name must have priority over a default in appsettings.json.
    internal static T Read<T>(IConfiguration cfg, string key, string previous_key, T fallback) where T : struct
    {
        if (cfg is IConfigurationRoot root)
        {
            foreach (var source in root.Providers.Reverse())
            {
                if (source.TryGet(key, out _)) return cfg.GetValue(key, fallback);
                if (source.TryGet(previous_key, out _)) return cfg.GetValue(previous_key, fallback);
            }
            return fallback;
        }
        return cfg.GetValue(cfg[key] is null ? previous_key : key, fallback);
    }

    internal static int StatementTimeout(IConfiguration cfg) =>
        Read(cfg, "agent:statement_timeout_ms", "Agent:StatementTimeoutMs", 5000);
}

public sealed class SqlValidator
{
    private readonly NpgsqlDataSource _ds;
    private readonly ILogger<SqlValidator> _log;
    private readonly int _estimated_row_threshold;
    private readonly SqlQueryPolicy _policy;
    public int max_rows => _policy.max_rows;
    private readonly int _timeout_ms;

    public SqlValidator(NpgsqlDataSource ds, ILogger<SqlValidator> log, IConfiguration cfg)
    {
        _ds = ds;
        _log = log;
        _policy = new SqlQueryPolicy(AgentSettings.Read(cfg, "agent:max_rows_returned", "Agent:MaxRowsReturned", 200));
        _timeout_ms = AgentSettings.StatementTimeout(cfg);
        _estimated_row_threshold = AgentSettings.Read(cfg, "agent:explain_refuse_rows", "Agent:ExplainRefuseRows", 1_000_000);
    }

    public StaticCheckResult ValidateStaticSql(string sql) => _policy.Check(sql);

    // --- REGION: EXPLAIN cardinality check
    public async Task<ExplainResult> CheckCardinalityAsync(string sql, CancellationToken ct = default)
    {
        NpgsqlConnection? conn = null;
        NpgsqlTransaction? tx = null;
        try
        {
            conn = await _ds.OpenConnectionAsync(ct);
            tx = await conn.BeginTransactionAsync(ct);
            await using (var st = new NpgsqlCommand($"SET LOCAL statement_timeout = {_timeout_ms};", conn, tx))
                await st.ExecuteNonQueryAsync(ct);
            await using var cmd = new NpgsqlCommand("EXPLAIN (FORMAT JSON) " + sql, conn, tx);
            var raw = (string?)await cmd.ExecuteScalarAsync(ct) ?? "[]";
            var estimated_row_count = GetMaxEstimatedRowCount(raw);
            await tx.RollbackAsync(ct);
            return estimated_row_count > _estimated_row_threshold
                ? ExplainResult.Refuse(estimated_row_count,
                    $"The plan estimates {estimated_row_count:N0} rows, above the estimated row threshold of {_estimated_row_threshold:N0}.")
                : ExplainResult.Allow(estimated_row_count);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (Exception ex) when (ex is NpgsqlException or IOException or TimeoutException
            or JsonException or InvalidOperationException or FormatException or OverflowException)
        {
            return ExplainResult.ParseError(ex.Message);
        }
        finally
        {
            // Disposal rolls back an unfinished transaction. Cleanup must not replace
            // the original database failure or the caller's cancellation.
            if (tx is not null)
                try { await tx.DisposeAsync(); }
                catch (Exception ex) { _log.LogWarning(ex, "EXPLAIN transaction cleanup failed"); }
            if (conn is not null)
                try { await conn.DisposeAsync(); }
                catch (Exception ex) { _log.LogWarning(ex, "EXPLAIN connection cleanup failed"); }
        }
    }

    internal static long GetMaxEstimatedRowCount(string raw)
    {
        using var document = JsonDocument.Parse(raw);
        var root = document.RootElement;
        if (root.ValueKind != JsonValueKind.Array || root.GetArrayLength() != 1 ||
            !root[0].TryGetProperty("Plan", out var plan))
            throw new JsonException(ServiceMessages.Get("PlanMissing"));
        return Visit(plan);

        static long Visit(JsonElement node)
        {
            if (!node.TryGetProperty("Plan Rows", out var value) || !value.TryGetInt64(out var rows) || rows < 0)
                throw new JsonException(ServiceMessages.Get("PlanRowsInvalid"));
            if (node.TryGetProperty("Plans", out var children))
                foreach (var child in children.EnumerateArray()) rows = Math.Max(rows, Visit(child));
            return rows;
        }
    }
}

public sealed record ExplainResult(bool allowed, long estimated_row_count, string? reason, bool parse_failed)
{
    public static ExplainResult Allow(long rows)            => new(true, rows, null, false);
    public static ExplainResult Refuse(long rows, string r) => new(false, rows, r, false);
    public static ExplainResult ParseError(string err)      => new(false, 0, err, true);
}
