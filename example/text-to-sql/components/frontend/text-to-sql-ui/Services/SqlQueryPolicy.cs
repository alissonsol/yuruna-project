// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42e37fab-c771-4218-af4a-5a7f82d777a0

using System.Globalization;

namespace TextToSqlUi.Services;

// This is a conservative generated-query check, not a PostgreSQL parser or an
// authorization boundary. Column grants on the read-only agent role protect the
// data even when a SQL expression represents a column indirectly.
public sealed class SqlQueryPolicy
{
    public int max_rows { get; }

    public SqlQueryPolicy(int max_rows)
    {
        if (max_rows <= 0) throw new ArgumentOutOfRangeException(nameof(max_rows));
        this.max_rows = max_rows;
    }

    public static bool IsPiiColumn(string name) =>
        name.Equals("email", StringComparison.OrdinalIgnoreCase)
        || name.Equals("phone", StringComparison.OrdinalIgnoreCase)
        || name.EndsWith("_pii", StringComparison.OrdinalIgnoreCase);

    public StaticCheckResult Check(string sql)
    {
        if (string.IsNullOrWhiteSpace(sql)) return StaticCheckResult.Fail("Empty SQL.");
        var text = sql.Trim();
        var tokens = Tokenize(text);
        if (tokens is null) return StaticCheckResult.Fail("Unterminated SQL token, unbalanced parentheses, or comments are not allowed.");
        if (tokens.Count > 0 && tokens[^1].kind == TokenKind.Symbol && tokens[^1].text == ";")
        {
            text = text[..tokens[^1].start].TrimEnd();
            tokens.RemoveAt(tokens.Count - 1);
        }
        if (tokens.Count == 0) return StaticCheckResult.Fail("Empty SQL.");
        if (tokens.Any(t => t.text == ";" && t.kind == TokenKind.Symbol))
            return StaticCheckResult.Fail("Multiple statements are not allowed.");
        if (!tokens[0].IsWord("SELECT") && !tokens[0].IsWord("WITH"))
            return StaticCheckResult.Fail("Only SELECT / WITH are allowed (read-only agent).");

        foreach (var token in tokens)
        {
            if (token.kind == TokenKind.Word && write_keywords.Contains(token.text))
                return StaticCheckResult.Fail("Write statements are not permitted (read-only agent).");
            if (token.is_identifier && IsPiiColumn(token.text))
                return StaticCheckResult.Fail($"Query references a PII column ('{token.text}'); selecting PII is not permitted.");
        }

        for (var i = 0; i < tokens.Count; i++)
        {
            if (tokens[i].text != "*" || tokens[i].kind != TokenKind.Symbol) continue;
            var is_count = i >= 2 && tokens[i - 1].text == "(" && tokens[i - 2].IsWord("COUNT")
                && i + 1 < tokens.Count && tokens[i + 1].text == ")";
            if (is_count) continue;
            // Multiplication has an operand on both sides. A qualified star or
            // a star leading a projection/list is an expansion, not arithmetic.
            if (i == 0 || i + 1 == tokens.Count || !EndsOperand(tokens[i - 1]) || !StartsOperand(tokens[i + 1]))
                return StaticCheckResult.Fail("Wildcard projections are not permitted; select explicit non-PII columns.");
        }

        if (HasWholeRowReference(tokens))
            return StaticCheckResult.Fail("Whole-row references are not permitted; select explicit non-PII columns.");

        // Tokenization excludes literals and quoted identifiers from keyword
        // detection, including parentheses inside those tokens. Keep ORDER BY
        // at its authored level and retain a smaller existing limit.
        var limit_index = tokens.FindIndex(t => t.depth == 0 && t.IsWord("LIMIT"));
        if (limit_index >= 0)
        {
            var start = limit_index + 1;
            var end = start;
            while (end < tokens.Count && !(tokens[end].depth == 0 &&
                   (tokens[end].IsWord("OFFSET") || tokens[end].IsWord("FOR")))) end++;
            if (start == end) return StaticCheckResult.Fail("LIMIT requires a row count.");
            var expression_start = tokens[start].start;
            var expression_end = end == tokens.Count ? text.Length : tokens[end].start;
            var expression = text[expression_start..expression_end].TrimEnd();
            var cap = max_rows.ToString(CultureInfo.InvariantCulture);
            string bounded;
            if (end == start + 1 && tokens[start].IsWord("ALL")) bounded = cap;
            else if (end == start + 1 && tokens[start].kind == TokenKind.Number &&
                     long.TryParse(expression, NumberStyles.None, CultureInfo.InvariantCulture, out var count))
                bounded = Math.Min(count, max_rows).ToString(CultureInfo.InvariantCulture);
            else bounded = $"LEAST(({expression}), {cap})";
            return StaticCheckResult.Ok(text[..expression_start] + bounded + (end < tokens.Count ? " " + text[expression_end..] : ""));
        }
        // FETCH uses different syntax for row limits. Keep the clause in the query.
        // The executor also limits the rows for FETCH WITH TIES and expressions.
        if (tokens.Any(t => t.depth == 0 && t.IsWord("FETCH"))) return StaticCheckResult.Ok(text);
        return StaticCheckResult.Ok(text + "\nLIMIT " + max_rows.ToString(CultureInfo.InvariantCulture));
    }

    private static readonly HashSet<string> write_keywords = new(StringComparer.OrdinalIgnoreCase)
    {
        "INSERT", "UPDATE", "DELETE", "DROP", "ALTER", "TRUNCATE", "GRANT", "REVOKE",
        "CREATE", "COPY", "CALL", "EXECUTE", "VACUUM", "REINDEX", "CLUSTER", "LOCK",
        "REFRESH", "SECURITY", "SET", "RESET", "BEGIN", "COMMIT", "ROLLBACK", "MERGE", "INTO"
    };

    private static bool EndsOperand(Token t) => t.kind is TokenKind.Number or TokenKind.Literal or TokenKind.QuotedIdentifier
        || t.text is ")" or "]" || t.kind == TokenKind.Word && !clause_words.Contains(t.text);
    private static bool StartsOperand(Token t) => t.text == "(" || EndsOperand(t);

    private static readonly HashSet<string> clause_words = new(StringComparer.OrdinalIgnoreCase)
    {
        "SELECT", "DISTINCT", "ALL", "FROM", "JOIN", "WHERE", "GROUP", "ORDER", "HAVING",
        "LIMIT", "OFFSET", "FETCH", "FOR", "UNION", "EXCEPT", "INTERSECT", "ON", "USING",
        "LEFT", "RIGHT", "FULL", "INNER", "OUTER", "CROSS", "WINDOW", "AS", "WITH"
    };

    private static bool HasWholeRowReference(List<Token> tokens)
    {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var declarations = new HashSet<int>();
        var from_depths = new HashSet<int>();
        for (var i = 0; i < tokens.Count - 1; i++)
        {
            from_depths.RemoveWhere(depth => depth > tokens[i].depth);
            if (tokens[i].kind == TokenKind.Word && from_end_words.Contains(tokens[i].text))
                from_depths.Remove(tokens[i].depth);
            var is_from = tokens[i].IsWord("FROM");
            if (is_from) from_depths.Add(tokens[i].depth);
            if (!is_from && !tokens[i].IsWord("JOIN") &&
                !(tokens[i].text == "," && from_depths.Contains(tokens[i].depth))) continue;
            var j = i + 1;
            if (tokens[j].IsWord("LATERAL") || tokens[j].IsWord("ONLY")) j++;
            if (j >= tokens.Count) continue;
            if (tokens[j].text == "(")
            {
                var depth = tokens[j].depth;
                while (++j < tokens.Count && !(tokens[j].text == ")" && tokens[j].depth == depth)) { }
                j++;
            }
            else
            {
                if (!tokens[j].is_identifier) continue;
                declarations.Add(j);
                while (j + 2 < tokens.Count && tokens[j + 1].text == "." && tokens[j + 2].is_identifier)
                {
                    j += 2;
                    declarations.Add(j);
                }
                names.Add(tokens[j].text);
                j++;
                if (j < tokens.Count && tokens[j].text == "(") continue; // table-valued function
            }
            if (j < tokens.Count && tokens[j].IsWord("AS")) j++;
            if (j < tokens.Count && tokens[j].is_identifier && !clause_words.Contains(tokens[j].text))
            {
                names.Add(tokens[j].text);
                declarations.Add(j);
            }
        }
        for (var i = 0; i < tokens.Count; i++)
        {
            if (!tokens[i].is_identifier || !names.Contains(tokens[i].text) || declarations.Contains(i)) continue;
            if (i + 1 < tokens.Count && (tokens[i + 1].text == "." || tokens[i + 1].text == "(")) continue;
            if (i > 0 && (tokens[i - 1].text == "." || tokens[i - 1].IsWord("AS"))) continue;
            if (i > 0 && i + 1 < tokens.Count && tokens[i + 1].IsWord("AS") &&
                (tokens[i - 1].IsWord("WITH") || tokens[i - 1].IsWord("RECURSIVE") || tokens[i - 1].text == ",")) continue;
            return true;
        }
        return false;
    }

    private static readonly HashSet<string> from_end_words = new(StringComparer.OrdinalIgnoreCase)
    {
        "SELECT", "WHERE", "GROUP", "ORDER", "HAVING", "LIMIT", "OFFSET", "FETCH", "FOR",
        "UNION", "EXCEPT", "INTERSECT", "WINDOW", "RETURNING"
    };

    private enum TokenKind { Word, QuotedIdentifier, Literal, Number, Symbol }
    private sealed record Token(string text, int start, int depth, TokenKind kind)
    {
        public bool IsWord(string word) => kind == TokenKind.Word && text.Equals(word, StringComparison.OrdinalIgnoreCase);
        public bool is_identifier => kind is TokenKind.Word or TokenKind.QuotedIdentifier;
    }

    private static List<Token>? Tokenize(string sql)
    {
        var tokens = new List<Token>();
        var depth = 0;
        for (var i = 0; i < sql.Length;)
        {
            if (char.IsWhiteSpace(sql[i])) { i++; continue; }
            var start = i;
            var c = sql[i];
            if (c == '\0' || i + 1 < sql.Length && (sql[i..(i + 2)] is "--" or "/*" or "*/")) return null;
            var escaped = (c is 'e' or 'E') && i + 1 < sql.Length && sql[i + 1] == '\'';
            if (escaped) { i++; c = '\''; }
            if (c is '\'' or '"')
            {
                var value = new System.Text.StringBuilder();
                i++;
                var closed = false;
                while (i < sql.Length)
                {
                    if (escaped && sql[i] == '\\') { i += 2; continue; }
                    if (sql[i] == c)
                    {
                        if (i + 1 < sql.Length && sql[i + 1] == c) { value.Append(c); i += 2; continue; }
                        i++; closed = true; break;
                    }
                    value.Append(sql[i++]);
                }
                if (!closed) return null;
                tokens.Add(new Token(value.ToString(), start, depth, c == '"' ? TokenKind.QuotedIdentifier : TokenKind.Literal));
                continue;
            }
            if (c == '$')
            {
                var tag_end = i + 1;
                while (tag_end < sql.Length && (char.IsLetterOrDigit(sql[tag_end]) || sql[tag_end] == '_')) tag_end++;
                if (tag_end < sql.Length && sql[tag_end] == '$')
                {
                    var tag = sql[i..(tag_end + 1)];
                    var end = sql.IndexOf(tag, tag_end + 1, StringComparison.Ordinal);
                    if (end < 0) return null;
                    tokens.Add(new Token(sql[(tag_end + 1)..end], i, depth, TokenKind.Literal));
                    i = end + tag.Length;
                    continue;
                }
            }
            if (char.IsLetter(c) || c == '_')
            {
                while (++i < sql.Length && (char.IsLetterOrDigit(sql[i]) || sql[i] is '_' or '$')) { }
                tokens.Add(new Token(sql[start..i], start, depth, TokenKind.Word));
                continue;
            }
            if (char.IsDigit(c))
            {
                while (++i < sql.Length && char.IsDigit(sql[i])) { }
                tokens.Add(new Token(sql[start..i], start, depth, TokenKind.Number));
                continue;
            }
            if (c == ')') { if (--depth < 0) return null; }
            tokens.Add(new Token(c.ToString(), i++, depth, TokenKind.Symbol));
            if (c == '(') depth++;
        }
        return depth == 0 ? tokens : null;
    }
}

public sealed record StaticCheckResult(bool allowed, string? reason, string? safe_sql)
{
    public static StaticCheckResult Ok(string safe) => new(true, null, safe);
    public static StaticCheckResult Fail(string why) => new(false, why, null);
}
