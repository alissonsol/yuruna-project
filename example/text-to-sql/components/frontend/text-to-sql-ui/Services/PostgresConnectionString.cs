// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 424c807d-802c-4c26-b2b3-d47bec94a71d
using Npgsql;

namespace TextToSqlUi.Services;

// Each deployment sets a new password for the read-only role.
// If the password has no source, startup fails. The repository contains no default password.
internal static class PostgresConnectionString
{
    internal const string ConnectionVariable = "TEXT2SQL_PG_CONN";
    internal const string PasswordVariable = "TEXT2SQL_PG_PASSWORD";
    internal const string ConfigurationKey = "ConnectionStrings:Postgres";

    // Priority: a complete connection string from the environment, then one from
    // configuration, then the role's password alone for a database on this machine.
    // An empty or blank value counts as unset, because a deployment that exports
    // an empty variable has not chosen a connection. A password that is not blank
    // is used exactly as given.
    internal static string Resolve(string? fromEnvironment, string? fromConfiguration, string? password)
    {
        if (!string.IsNullOrWhiteSpace(fromEnvironment)) return fromEnvironment;
        if (!string.IsNullOrWhiteSpace(fromConfiguration)) return fromConfiguration;
        if (!string.IsNullOrWhiteSpace(password))
        {
            // The builder puts quotation marks around passwords with special characters.
            // These characters could change the keywords in a connection string.
            return new NpgsqlConnectionStringBuilder
            {
                Host = "localhost",
                Username = "yuruna_agent_ro",
                Password = password,
                Database = "yuruna_demo",
            }.ConnectionString;
        }
        throw new InvalidOperationException(
            $"No PostgreSQL connection is configured. Set {ConnectionVariable} to a complete connection string, " +
            $"or set {ConfigurationKey} (for example with the ConnectionStrings__Postgres environment variable or user secrets), " +
            $"or set {PasswordVariable} to the password of the yuruna_agent_ro role to connect to PostgreSQL on localhost.");
    }
}
