// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42475407-5851-4f4a-bbdc-2c99f7344271
// The catalog uses the database schema and table scores to select a schema slice.
// See https://yuruna.link/4286c679-0007

using Npgsql;

namespace TextToSqlUi.Services;

public sealed class SchemaCatalog
{
    private readonly NpgsqlDataSource _ds;
    private readonly ILogger<SchemaCatalog> _log;
    private readonly object _cache_lock = new();
    private Task<IReadOnlyList<TableInfo>>? _cache;
    private readonly System.Runtime.CompilerServices.ConditionalWeakTable<IReadOnlyList<TableInfo>, Dictionary<string, TableInfo>> _indexes = new();

    public SchemaCatalog(NpgsqlDataSource ds, ILogger<SchemaCatalog> log)
    {
        _ds = ds;
        _log = log;
    }

    public Task<IReadOnlyList<TableInfo>> GetAllAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        Task<IReadOnlyList<TableInfo>> task;
        lock (_cache_lock)
        {
            if (_cache is null || _cache.IsFaulted || _cache.IsCanceled) _cache = LoadAsync();
            task = _cache;
        }
        // One caller canceling must not poison the shared catalog load.
        return ct.CanBeCanceled ? task.WaitAsync(ct) : task;
    }

    internal static bool IsPiiColumn(string column_name) => SqlQueryPolicy.IsPiiColumn(column_name);

    // --- REGION: Public retriever
    // Returns the k most relevant tables (by hybrid score) plus their direct
    // FK neighbors. The string form is what the SQL generator sees.
    public async Task<SchemaRetrievalResult> GetRelevantSchemaAsync(string question, int k = 6, CancellationToken ct = default)
    {
        var all = await GetAllAsync(ct);
        var by_name = _indexes.GetValue(all, tables => tables.ToDictionary(t => t.name, StringComparer.Ordinal));
        var q_tokens = Tokenize(question);

        // Score by token-overlap against the table's "search blob"
        // (table name + column names + comment).
        var scored = all
            .Select(t => (t, score: ScoreTable(t, q_tokens)))
            .OrderByDescending(x => x.score)
            .ToList();

        // Pull top-k, then one-hop FK expansion.
        var top_k = scored.Take(k).Where(x => x.score > 0).Select(x => x.t).ToList();
        if (top_k.Count == 0)
        {
            // Fallback: deterministic seed of the 4 most central tables so
            // an out-of-domain question still gets something to chew on.
            top_k = all.Where(t => t.name is "customer" or "subscription" or "plan_tier" or "churn_event")
                     .ToList();
        }

        var expanded = new Dictionary<string, TableInfo>(top_k.ToDictionary(t => t.name));
        foreach (var t in top_k)
        {
            foreach (var (neighbor, _) in t.fk_out)
            {
                if (!expanded.ContainsKey(neighbor))
                {
                    if (by_name.TryGetValue(neighbor, out var n)) expanded[neighbor] = n;
                }
            }
        }

        return new SchemaRetrievalResult(expanded.Values.ToList(), Format(expanded.Values));
    }

    private static int ScoreTable(TableInfo t, HashSet<string> q_tokens)
    {
        int s = 0;
        foreach (var tok in q_tokens)
        {
            if (t.search_blob.Contains(tok, StringComparison.OrdinalIgnoreCase)) s += 1;
            // exact name match weighs more
            if (t.name.Equals(tok, StringComparison.OrdinalIgnoreCase)) s += 5;
            if (t.columns.Any(c => c.name.Equals(tok, StringComparison.OrdinalIgnoreCase))) s += 3;
        }
        return s;
    }

    private static readonly HashSet<string> stop_words = new(StringComparer.OrdinalIgnoreCase)
    {
        "the","a","an","of","in","by","for","and","or","on","at","to","from","with",
        "how","what","when","where","which","who","is","are","was","were","be","been",
        "show","give","me","my","our","us","please","list","find","get","top","last",
        "this","that","these","those","each","every","per",
    };
    private static HashSet<string> Tokenize(string q)
    {
        return q
            .Split(new[] { ' ', ',', '.', '?', '!', '/', '(', ')', '-', '_', '\'', '"' },
                   StringSplitOptions.RemoveEmptyEntries)
            .Select(s => s.Trim().ToLowerInvariant())
            .Where(s => s.Length >= 3 && !stop_words.Contains(s))
            .ToHashSet();
    }

    // --- REGION: Prompt format
    // Compact YAML-like text keeps join relationships visible to the model.
    private static string Format(IEnumerable<TableInfo> tables)
    {
        var sb = new System.Text.StringBuilder();
        sb.AppendLine("# Relevant schema slice (FK-expanded)");
        foreach (var t in tables.OrderBy(t => t.name))
        {
            sb.AppendLine($"- table: {t.name}");
            if (!string.IsNullOrWhiteSpace(t.comment))
                sb.AppendLine($"  doc: \"{t.comment.Replace("\"", "'")}\"");
            sb.AppendLine("  columns:");
            foreach (var c in t.columns)
            {
                var pii = c.is_pii ? " [PII]" : "";
                sb.AppendLine($"    - {c.name}: {c.data_type}{pii}");
            }
            if (t.fk_out.Count > 0)
            {
                sb.AppendLine("  foreign_keys:");
                foreach (var (n, edge) in t.fk_out)
                    sb.AppendLine($"    - {edge} -> {n}");
            }
        }
        return sb.ToString();
    }

    // --- REGION: Catalog build
    private async Task<IReadOnlyList<TableInfo>> LoadAsync()
    {
        var by_name = new Dictionary<string, TableInfo>(StringComparer.OrdinalIgnoreCase);

        await using var conn = await _ds.OpenConnectionAsync();

        // Tables + comments
        const string SQL_TABLES = @"
            SELECT c.relname,
                   COALESCE(obj_description(c.oid, 'pg_class'), '') AS comment
              FROM pg_class c
              JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE c.relkind = 'r'
               AND n.nspname = 'public'
               AND has_any_column_privilege(c.oid, 'SELECT')
             ORDER BY c.relname;";

        await using (var cmd = new NpgsqlCommand(SQL_TABLES, conn))
        await using (var rdr = await cmd.ExecuteReaderAsync())
        {
            while (await rdr.ReadAsync())
            {
                var name = rdr.GetString(0);
                var cmt  = rdr.GetString(1);
                by_name[name] = new TableInfo(name, cmt);
            }
        }

        // Columns
        const string SQL_COLS = @"
            SELECT table_name, column_name, data_type, is_nullable
              FROM information_schema.columns
             WHERE table_schema = 'public'
             ORDER BY table_name, ordinal_position;";

        await using (var cmd = new NpgsqlCommand(SQL_COLS, conn))
        await using (var rdr = await cmd.ExecuteReaderAsync())
        {
            while (await rdr.ReadAsync())
            {
                var tbl = rdr.GetString(0);
                if (!by_name.TryGetValue(tbl, out var ti)) continue;
                if (IsPiiColumn(rdr.GetString(1))) continue;
                var col = new ColumnInfo(
                    name: rdr.GetString(1),
                    data_type: rdr.GetString(2),
                    nullable: rdr.GetString(3) == "YES",
                    is_pii: IsPiiColumn(rdr.GetString(1))
                );
                ti.columns.Add(col);
            }
        }

        // information_schema.table_constraints hides constraints from a role
        // with only SELECT privileges. Read catalog identities and restrict both
        // ends to columns the agent can actually select.
        const string SQL_FKS = @"
            SELECT src.relname, sa.attname, dst.relname, da.attname
              FROM pg_constraint fk
              JOIN pg_class src ON src.oid = fk.conrelid
              JOIN pg_namespace sn ON sn.oid = src.relnamespace
              JOIN pg_class dst ON dst.oid = fk.confrelid
              JOIN pg_namespace dn ON dn.oid = dst.relnamespace
              CROSS JOIN LATERAL unnest(fk.conkey, fk.confkey) AS cols(srcnum, dstnum)
              JOIN pg_attribute sa ON sa.attrelid = src.oid AND sa.attnum = cols.srcnum
              JOIN pg_attribute da ON da.attrelid = dst.oid AND da.attnum = cols.dstnum
             WHERE fk.contype = 'f' AND sn.nspname = 'public' AND dn.nspname = 'public'
               AND has_column_privilege(src.oid, sa.attnum, 'SELECT')
               AND has_column_privilege(dst.oid, da.attnum, 'SELECT')
             ORDER BY src.relname, fk.conname, sa.attnum;";

        await using (var cmd = new NpgsqlCommand(SQL_FKS, conn))
        await using (var rdr = await cmd.ExecuteReaderAsync())
        {
            while (await rdr.ReadAsync())
            {
                var src = rdr.GetString(0);
                var src_col = rdr.GetString(1);
                var tgt = rdr.GetString(2);
                var tgt_col = rdr.GetString(3);
                if (!IsPiiColumn(src_col) && !IsPiiColumn(tgt_col) && by_name.ContainsKey(tgt) && by_name.TryGetValue(src, out var ti))
                    ti.fk_out.Add((tgt, $"{src_col}->{tgt}.{tgt_col}"));
            }
        }

        // Pre-compute the search blob (lowercased) for fast scoring.
        foreach (var t in by_name.Values) t.FreezeSearchBlob();

        _log.LogInformation("SchemaCatalog loaded {Count} tables.", by_name.Count);
        return by_name.Values.ToList();
    }
}

// --- REGION: Records
public sealed class TableInfo
{
    public string name { get; }
    public string comment { get; }
    public List<ColumnInfo> columns { get; } = new();
    public List<(string Neighbor, string Edge)> fk_out { get; } = new();
    public string search_blob { get; private set; } = "";

    public TableInfo(string name, string comment)
    {
        this.name = name;
        this.comment = comment;
    }

    internal void FreezeSearchBlob()
    {
        var cols = string.Join(' ', columns.Select(c => c.name));
        search_blob = $"{name} {cols} {comment}".ToLowerInvariant();
    }
}

public sealed record ColumnInfo(string name, string data_type, bool nullable, bool is_pii);

public sealed record SchemaRetrievalResult(IReadOnlyList<TableInfo> tables, string formatted_prompt);
