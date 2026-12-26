// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 427ccddc-5d65-441a-82e6-d9e3078a4cf5

using System.Data.Common;

namespace TextToSqlUi.Services;

public static class SqlResultReader
{
    public static async Task<List<object?[]>> ReadRowsAsync(DbDataReader reader, int max_rows, CancellationToken ct = default)
    {
        if (max_rows <= 0) throw new ArgumentOutOfRangeException(nameof(max_rows));
        var rows = new List<object?[]>();
        // Check the cap before advancing, so no extra row is consumed and the
        // database's ordering and any smaller SQL limit are preserved.
        while (rows.Count < max_rows && await reader.ReadAsync(ct))
        {
            var row = new object?[reader.FieldCount];
            for (var i = 0; i < reader.FieldCount; i++)
                row[i] = reader.IsDBNull(i) ? null : reader.GetValue(i);
            rows.Add(row);
        }
        return rows;
    }
}
