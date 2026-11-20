using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;

const int discoveryPort = 47990, streamPort = 47991;
if (args.Contains("--stop")) {
    if (EventWaitHandle.TryOpenExisting("Local\\InvntyWartuneServerStop", out var running)) {
        using (running) running.Set();
    }
    return;
}
var dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Invnty", "WartuneServer");
Directory.CreateDirectory(dataDir);
using var singleton = new Mutex(true, "Local\\InvntyWartuneServer", out var isFirst);
if (!isFirst) return;
try {
    var pinPath = Path.Combine(dataDir, "pairing-code.txt");
    if (!File.Exists(pinPath)) File.WriteAllText(pinPath, RandomNumberGenerator.GetInt32(10000000, 100000000).ToString());
    var pin = File.ReadAllText(pinPath).Trim();
    var certPath = Path.Combine(dataDir, "server.pfx");
    if (!File.Exists(certPath)) {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest("CN=Wartune Local Server", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        using var created = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(5));
        File.WriteAllBytes(certPath, created.Export(X509ContentType.Pfx));
    }
    var certificate = X509CertificateLoader.LoadPkcs12FromFile(certPath, null);
    var fingerprint = Convert.ToHexString(SHA256.HashData(certificate.RawData)).ToLowerInvariant();
    var tokenPath = Path.Combine(dataDir, "phone-token.txt");
    if (!File.Exists(tokenPath)) File.WriteAllText(tokenPath, Convert.ToHexString(RandomNumberGenerator.GetBytes(32)));
    var token = File.ReadAllText(tokenPath).Trim();
    var attempts = new ConcurrentDictionary<string, (DateTime start, int count)>();
    var worker = new GameWorker(Path.Combine(AppContext.BaseDirectory, "WartuneDesktop.exe"));
    var builder = WebApplication.CreateBuilder(args);
    builder.Logging.ClearProviders();
    builder.WebHost.ConfigureKestrel(options => {
        options.Limits.MaxRequestBodySize = 8192;
        options.Listen(IPAddress.Any, streamPort, endpoint => endpoint.UseHttps(certificate));
    });
    var app = builder.Build();
    app.Use(async (context, next) => {
        var ip = context.Connection.RemoteIpAddress;
        if (ip is null || !IsLocal(ip)) { context.Response.StatusCode = 403; return; }
        await next(context);
    });
    var info = new { type = "wartune-server", version = 1, name = Environment.MachineName, port = streamPort, fingerprint };
    app.MapGet("/info", () => Results.Json(info));
    app.MapPost("/pair", async (HttpContext context) => {
        string peer = context.Connection.RemoteIpAddress!.ToString();
        var attempt = attempts.AddOrUpdate(peer, (DateTime.UtcNow, 1), (_, previous) =>
            DateTime.UtcNow - previous.start > TimeSpan.FromMinutes(1) ? (DateTime.UtcNow, 1) : (previous.start, previous.count + 1));
        if (attempt.count > 5) return Results.StatusCode(429);
        try {
            using var body = await JsonDocument.ParseAsync(context.Request.Body);
            var supplied = body.RootElement.GetProperty("pin").GetString() ?? "";
            if (!Same(supplied, pin)) return Results.Unauthorized();
            return Results.Json(new { token, fingerprint });
        } catch { return Results.BadRequest(); }
    });
    app.UseWebSockets(new WebSocketOptions { KeepAliveInterval = TimeSpan.FromSeconds(20) });
    int connected = 0;
    app.Map("/stream", async (HttpContext context) => {
        if (!Same(context.Request.Headers.Authorization.ToString(), "Bearer " + token)) { context.Response.StatusCode = 401; return; }
        if (!context.WebSockets.IsWebSocketRequest) { context.Response.StatusCode = 400; return; }
        if (Interlocked.CompareExchange(ref connected, 1, 0) != 0) { context.Response.StatusCode = 409; return; }
        try {
            worker.EnsureStarted();
            worker.Send("resume");
            using var socket = await context.WebSockets.AcceptWebSocketAsync();
            using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(context.RequestAborted);
            using var ready = new SemaphoreSlim(1, 1);
            var send = Task.Run(async () => {
                while (!lifetime.IsCancellationRequested && socket.State == WebSocketState.Open) {
                    await ready.WaitAsync(lifetime.Token);
                    if (!worker.Alive) throw new IOException("Game engine stopped");
                    byte[]? frame;
                    while ((frame = worker.Frame) is null) {
                        if (!worker.Alive) throw new IOException("Game engine stopped");
                        await Task.Delay(100, lifetime.Token);
                    }
                    await socket.SendAsync(frame, WebSocketMessageType.Binary, true, lifetime.Token);
                    await Task.Delay(90, lifetime.Token);
                }
            });
            var receive = Task.Run(async () => {
                byte[] buffer = new byte[8192];
                while (socket.State == WebSocketState.Open && !lifetime.IsCancellationRequested) {
                    var received = await socket.ReceiveAsync(buffer, lifetime.Token);
                    if (received.MessageType == WebSocketMessageType.Close) break;
                    if (!received.EndOfMessage || received.MessageType != WebSocketMessageType.Text) break;
                    string message = Encoding.UTF8.GetString(buffer, 0, received.Count);
                    if (message == "ack") { if (ready.CurrentCount == 0) ready.Release(); continue; }
                    using var json = JsonDocument.Parse(message);
                    var e = json.RootElement;
                    string kind = e.GetProperty("type").GetString() ?? "";
                    if (kind is "down" or "move" or "up" or "wheel") {
                        int x = Math.Clamp(e.GetProperty("x").GetInt32(), 0, 1279);
                        int y = Math.Clamp(e.GetProperty("y").GetInt32(), 0, 719);
                        int delta = e.TryGetProperty("delta", out var d) ? Math.Clamp(d.GetInt32(), -1200, 1200) : 0;
                        worker.Send($"{kind} {x} {y} {delta}");
                    } else if (kind == "text") {
                        string text = e.GetProperty("text").GetString() ?? "";
                        if (text.Length <= 1024 && !text.Contains('\n') && !text.Contains('\r')) worker.Send("text " + text);
                    } else if (kind == "key") {
                        int key = e.GetProperty("key").GetInt32();
                        if (key is 8 or 9 or 13 or 27 or 32 or 37 or 38 or 39 or 40 or 46) worker.Send($"key {key}");
                    } else if (kind is "reload" or "back") worker.Send(kind);
                }
            });
            await Task.WhenAny(send, receive);
            lifetime.Cancel();
            socket.Abort();
            try { await Task.WhenAll(send, receive); } catch (OperationCanceledException) { } catch (WebSocketException) { }
        } catch (Exception exception) {
            File.AppendAllText(Path.Combine(dataDir, "server.log"), $"{DateTime.UtcNow:O} {exception.GetType().Name}\n");
        } finally {
            worker.Send("up 0 0");
            worker.Send("pause");
            Interlocked.Exchange(ref connected, 0);
        }
    });
    app.Lifetime.ApplicationStopping.Register(worker.Stop);
    using var stopEvent = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\InvntyWartuneServerStop");
    _ = Task.Run(() => { stopEvent.WaitOne(); app.Lifetime.StopApplication(); });
    _ = Task.Run(async () => {
        using var udp = new UdpClient(new IPEndPoint(IPAddress.Any, discoveryPort));
        byte[] response = JsonSerializer.SerializeToUtf8Bytes(info);
        while (!app.Lifetime.ApplicationStopping.IsCancellationRequested) {
            try {
                var request = await udp.ReceiveAsync(app.Lifetime.ApplicationStopping);
                if (IsLocal(request.RemoteEndPoint.Address) && Encoding.ASCII.GetString(request.Buffer) == "WARTUNE_DISCOVER_V1")
                    await udp.SendAsync(response, request.RemoteEndPoint);
            } catch (OperationCanceledException) { break; }
        }
    });
    await app.RunAsync();
} catch (Exception exception) {
    File.AppendAllText(Path.Combine(dataDir, "server.log"), $"{DateTime.UtcNow:O} Startup: {exception.GetType().Name}: {exception.Message}\n");
}

static bool Same(string a, string b) => CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(a), Encoding.UTF8.GetBytes(b));
static bool IsLocal(IPAddress ip) {
    if (IPAddress.IsLoopback(ip)) return true;
    byte[] b = ip.MapToIPv4().GetAddressBytes();
    return b[0] == 10 || b[0] == 192 && b[1] == 168 || b[0] == 172 && b[1] >= 16 && b[1] <= 31;
}

sealed class GameWorker(string executable) {
    Process? process;
    byte[]? frame;
    readonly object gate = new();
    public byte[]? Frame => Volatile.Read(ref frame);
    public bool Alive => process is { HasExited: false };
    public void EnsureStarted() {
        lock (gate) {
            if (Alive) return;
            frame = null;
            process?.Dispose();
            process = Process.Start(new ProcessStartInfo(executable, "--stream-worker") {
                UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardInputEncoding = new UTF8Encoding(false),
            }) ?? throw new IOException("Could not start engine");
            var child = process;
            _ = Task.Run(async () => { while (await child.StandardError.ReadLineAsync() is not null) { } });
            _ = Task.Run(async () => {
                var input = child.StandardOutput.BaseStream;
                byte[] prefix = new byte[4];
                try {
                    while (!child.HasExited) {
                        await input.ReadExactlyAsync(prefix);
                        int length = BinaryPrimitives.ReadInt32LittleEndian(prefix);
                        if (length <= 0 || length > 8_000_000) break;
                        byte[] image = new byte[length]; await input.ReadExactlyAsync(image);
                        Volatile.Write(ref frame, image);
                    }
                } catch (IOException) { } catch (ObjectDisposedException) { }
            });
        }
    }
    public void Send(string command) {
        lock (gate) {
            try { if (Alive) { process!.StandardInput.WriteLine(command); process.StandardInput.Flush(); } }
            catch (IOException) { }
        }
    }
    public void Stop() {
        Send("quit");
        if (process is { HasExited: false } && !process.WaitForExit(3000)) process.Kill(true);
    }
}
