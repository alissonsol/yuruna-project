// LICENSEURI https://yuruna.link/license
// Copyright (c) 2019-2026 by Alisson Sol et al.
// GUID: 42589387-2c00-4f37-82c0-312f24c313d4
// The ASP.NET Core host connects the services for the SQL agent.
// See https://yuruna.link/4286c679-0007
using Npgsql;
using TextToSqlUi.Services;

// --- REGION: Initialize application
var builder = WebApplication.CreateBuilder(args);

builder.Services.AddRazorPages();

// --- REGION: PostgreSQL data source
// Credentials and connection-source precedence: https://yuruna.link/4286c679-0004
var pg_conn = PostgresConnectionString.Resolve(
    Environment.GetEnvironmentVariable(PostgresConnectionString.CONNECTION_VARIABLE),
    builder.Configuration[PostgresConnectionString.CONFIGURATION_KEY],
    Environment.GetEnvironmentVariable(PostgresConnectionString.PASSWORD_VARIABLE));

var ds_builder = new NpgsqlDataSourceBuilder(pg_conn);
builder.Services.AddSingleton(ds_builder.Build());

// --- REGION: Agent stack
builder.Services.AddSingleton<SchemaCatalog>();
builder.Services.AddSingleton<SqlValidator>();

// --- REGION: Select language model
// Local selection keeps the schema and question off third-party APIs.
// Provider precedence: https://yuruna.link/4286c679-0007
// OLLAMA_HOST / OLLAMA_MODEL override http://127.0.0.1:11434 / localcoder.
var use_local_model = Environment.GetEnvironmentVariable("USE_LOCAL_MODEL");
var anthropic_api_key = Environment.GetEnvironmentVariable("ANTHROPIC_API_KEY");
if (!string.IsNullOrEmpty(use_local_model))
    builder.Services.AddSingleton<ISqlGenerator>(sp =>
        new OllamaLlmClient(
            sp.GetRequiredService<ILogger<OllamaLlmClient>>(),
            Environment.GetEnvironmentVariable("OLLAMA_HOST"),
            Environment.GetEnvironmentVariable("OLLAMA_MODEL")));
else if (!string.IsNullOrEmpty(anthropic_api_key))
    builder.Services.AddSingleton<ISqlGenerator>(sp =>
        new ClaudeLlmClient(
            anthropic_api_key,
            sp.GetRequiredService<ILogger<ClaudeLlmClient>>()));
else
    builder.Services.AddSingleton<ISqlGenerator, RuleBasedSqlGenerator>();

builder.Services.AddSingleton<AgentOrchestrator>();

// --- REGION: Configure HTTP pipeline
var app = builder.Build();

if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error");
    // The default HSTS value is 30 days. You may want to change this for production scenarios, see https://aka.ms/aspnetcore-hsts.
    app.UseHsts();
}

app.UseRequestLocalization(new RequestLocalizationOptions()
    .SetDefaultCulture("en-US")
    .AddSupportedCultures("en-US", "pt-BR", "zh-CN", "he-IL")
    .AddSupportedUICultures("en-US", "pt-BR", "zh-CN", "he-IL"));
app.UseStaticFiles();
app.UseRouting();
app.UseAuthorization();
app.MapRazorPages();

// --- REGION: Run application
app.Run();
