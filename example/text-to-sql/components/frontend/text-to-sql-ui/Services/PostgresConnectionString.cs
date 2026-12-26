// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 424c807d-802c-4c26-b2b3-d47bec94a71d
using Npgsql;

namespace TextToSqlUi.Services;

// Each deployment sets a new password for the read-only role.
// If the password has no source, startup fails. The repository contains no default password.
internal static class PostgresConnectionString
{
    internal const string CONNECTION_VARIABLE = "TEXT2SQL_PG_CONN";
    internal const string PASSWORD_VARIABLE = "TEXT2SQL_PG_PASSWORD";
    internal const string CONFIGURATION_KEY = "ConnectionStrings:Postgres";

    // Priority: a complete connection string from the environment, then one from
    // configuration, then the role's password alone for a database on this machine.
    // An empty or blank value counts as unset, because a deployment that exports
    // an empty variable has not chosen a connection. A password that is not blank
    // is used exactly as given.
    internal static string Resolve(string? from_environment, string? from_configuration, string? password)
    {
        if (!string.IsNullOrWhiteSpace(from_environment)) return from_environment;
        if (!string.IsNullOrWhiteSpace(from_configuration)) return from_configuration;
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
            $"No PostgreSQL connection is configured. Set {CONNECTION_VARIABLE} to a complete connection string, " +
            $"or set {CONFIGURATION_KEY} (for example with the ConnectionStrings__Postgres environment variable or user secrets), " +
            $"or set {PASSWORD_VARIABLE} to the password of the yuruna_agent_ro role to connect to PostgreSQL on localhost.");
    }
}
