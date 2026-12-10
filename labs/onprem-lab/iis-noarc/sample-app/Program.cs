using System.Text.Json;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

app.MapGet("/", () => Results.Content("""
<!DOCTYPE html>
<html>
<head><title>SRE Agent On-Prem Lab</title></head>
<body>
  <h1>SRE Agent On-Prem IIS Lab</h1>
  <p>The application is running normally.</p>
  <h2>Diagnostic endpoints</h2>
  <ul>
    <li><a href="/api/health">/api/health</a> - Health check</li>
    <li><a href="/api/slow">/api/slow</a> - Slow request</li>
    <li><a href="/api/error">/api/error</a> - HTTP 500</li>
    <li><a href="/api/cpu">/api/cpu</a> - Trigger demo CPU condition</li>
  </ul>
</body>
</html>
""", "text/html"));

app.MapGet("/api/health", () => Results.Ok(new { status = "Healthy", machine = Environment.MachineName, timestamp = DateTimeOffset.UtcNow }));

app.MapGet("/api/slow", async () => {
    await Task.Delay(TimeSpan.FromSeconds(8));
    return Results.Ok(new { message = "Request completed after an intentional delay.", delaySeconds = 8, timestamp = DateTimeOffset.UtcNow });
});

app.MapGet("/api/error", () => Results.Json(new { error = "Simulated application failure", timestamp = DateTimeOffset.UtcNow }, statusCode: StatusCodes.Status500InternalServerError));

app.MapGet("/api/cpu", () => {
    var durationMinutes = Random.Shared.Next(3, 6);
    var expiresUtc = DateTimeOffset.UtcNow.AddMinutes(durationMinutes);
    var markerPath = @"C:\ProgramData\SreOnPremLab\high-cpu.json";
    Directory.CreateDirectory(Path.GetDirectoryName(markerPath)!);
    File.WriteAllText(markerPath, JsonSerializer.Serialize(new { triggeredUtc = DateTimeOffset.UtcNow, expiresUtc, simulatedCpuPercent = 95 }));
    return Results.Ok(new { message = "CPU pressure condition triggered.", cpuPercent = 95, durationMinutes, expiresUtc });
});

app.Run();
