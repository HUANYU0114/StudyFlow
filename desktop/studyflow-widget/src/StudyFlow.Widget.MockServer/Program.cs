using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.MockServer;

/// <summary>
/// **模拟主程序**的本地桥接服务端。用途是让抽屉的 IPC 全链路在没有 Flutter 主程序的情况下
/// 可被验证：鉴权、回执状态、幂等、outbox 回放、快照重写。
///
/// <para>为什么不用 <c>HttpListener</c>：它在 Windows 上走 http.sys，非管理员账户绑定
/// <c>http://127.0.0.1:port/</c> 通常需要 urlacl 预留，会失败。这里用 <see cref="TcpListener"/>
/// 手写最小 HTTP/1.1 子集——单请求单连接、Content-Length、UTF-8 JSON，足够覆盖契约。</para>
///
/// <para>它与真实主程序的差别只有一处：不接 SQLite，只在内存/JSON 里改状态。
/// 契约（<c>IPC_CONTRACT.md</c>）的字段与状态码完全一致。</para>
/// </summary>
public static class Program
{
    private static readonly JsonSerializerOptions Options = Json.Options;

    /// <summary>applied_actions 表：actionId → 首次回执。保留到进程退出（真实实现保留 7 天）。</summary>
    private static readonly Dictionary<string, ActionReceipt> AppliedActions = new(StringComparer.Ordinal);

    private static string _mode = "normal";
    private static int _busyRemaining;
    private static string _token = string.Empty;
    private static int _revision = 1;
    private static JsonDocument? _feedDocument;
    private static readonly object Gate = new();

    public static int Main(string[] args)
    {
        // 中文日志要能在任何代码页的控制台里正确显示
        try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }

        var port = ReadIntOption(args, "--port", 0);
        var feedPath = ReadOption(args, "--feed");
        var mode = ReadOption(args, "--mode") ?? "normal";
        var durationSec = ReadIntOption(args, "--duration", 0);
        var consumeOutbox = args.Contains("--consume-outbox");
        var widgetDir = ReadOption(args, "--widget-dir");

        if (!string.IsNullOrWhiteSpace(widgetDir))
        {
            Environment.SetEnvironmentVariable(WidgetPaths.RootOverrideVariable, widgetDir);
        }

        WidgetPaths.EnsureRoot();

        _mode = mode;
        _busyRemaining = mode == "busy" ? ReadIntOption(args, "--busy-count", 2) : 0;

        // 载入夹具快照（没有就造一个空快照，保证 feed.json 存在）。
        _feedDocument = LoadFeed(feedPath);
        WriteFeedFile();

        _token = NewToken();

        var listener = new TcpListener(IPAddress.Loopback, port);
        listener.Start();
        var actualPort = ((IPEndPoint)listener.LocalEndpoint).Port;

        WriteEndpointFile(actualPort);

        Log($"MOCK_READY port={actualPort} mode={_mode} dir={WidgetPaths.Root}");
        Log($"MOCK_TOKEN_LEN={_token.Length}（token 不打印）");
        Log($"MOCK_FEED={WidgetPaths.Feed}");

        if (consumeOutbox)
        {
            ConsumeOutbox();
        }

        var stopping = false;

        if (durationSec > 0)
        {
            var timer = new Timer(_ =>
            {
                stopping = true;
                listener.Stop();
            }, null, TimeSpan.FromSeconds(durationSec), Timeout.InfiniteTimeSpan);

            GC.KeepAlive(timer);
        }

        try
        {
            while (!stopping)
            {
                TcpClient client;
                try
                {
                    client = listener.AcceptTcpClient();
                }
                catch (SocketException)
                {
                    break;
                }

                try
                {
                    Handle(client);
                }
                catch (Exception ex)
                {
                    Log($"MOCK_ERROR {ex.GetType().Name}: {ex.Message}");
                }
                finally
                {
                    client.Dispose();
                }
            }
        }
        finally
        {
            listener.Stop();
            DeleteEndpointFile();
            Log("MOCK_STOPPED");
        }

        return 0;
    }

    // ------------------------------------------------------------------
    // HTTP 最小实现
    // ------------------------------------------------------------------

    private static void Handle(TcpClient client)
    {
        using var stream = client.GetStream();
        stream.ReadTimeout = 5000;
        stream.WriteTimeout = 5000;

        var headerBuffer = new List<byte>(1024);
        var one = new byte[1];

        // 读到 CRLFCRLF
        while (headerBuffer.Count < 8192)
        {
            if (stream.Read(one, 0, 1) <= 0)
            {
                return;
            }

            headerBuffer.Add(one[0]);
            var count = headerBuffer.Count;
            if (count >= 4
                && headerBuffer[count - 4] == 13 && headerBuffer[count - 3] == 10
                && headerBuffer[count - 2] == 13 && headerBuffer[count - 1] == 10)
            {
                break;
            }
        }

        var headerText = Encoding.ASCII.GetString(headerBuffer.ToArray());
        var lines = headerText.Split("\r\n", StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length == 0)
        {
            return;
        }

        var requestLine = lines[0].Split(' ');
        if (requestLine.Length < 3)
        {
            WriteResponse(stream, 400, "Bad Request", ErrorBody("bad-request", "畸形请求行"));
            return;
        }

        var method = requestLine[0];
        var path = requestLine[1];

        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines.Skip(1))
        {
            var index = line.IndexOf(':');
            if (index > 0)
            {
                headers[line[..index].Trim()] = line[(index + 1)..].Trim();
            }
        }

        // 防 DNS rebinding：只接受 127.0.0.1 的 Host。
        if (headers.TryGetValue("Host", out var host)
            && !host.StartsWith("127.0.0.1:", StringComparison.Ordinal)
            && !host.Equals("127.0.0.1", StringComparison.Ordinal))
        {
            Log($"MOCK_REJECT_HOST host={host}");
            WriteResponse(stream, 403, "Forbidden", ErrorBody("bad-host", "Host 必须是 127.0.0.1"));
            return;
        }

        var contentLength = headers.TryGetValue("Content-Length", out var rawLength)
            && int.TryParse(rawLength, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed)
                ? parsed
                : 0;

        if (contentLength > 4096)
        {
            Log($"MOCK_REJECT_SIZE bytes={contentLength}");
            WriteResponse(stream, 413, "Payload Too Large", ErrorBody("too-large", "请求体超过 4 KB"));
            return;
        }

        var body = new byte[contentLength];
        var read = 0;
        while (read < contentLength)
        {
            var got = stream.Read(body, read, contentLength - read);
            if (got <= 0)
            {
                break;
            }

            read += got;
        }

        if (!method.Equals("POST", StringComparison.OrdinalIgnoreCase) || path != "/action")
        {
            WriteResponse(stream, 404, "Not Found", ErrorBody("not-found", "只有 POST /action"));
            return;
        }

        HandleAction(stream, headers, Encoding.UTF8.GetString(body, 0, read));
    }

    private static void HandleAction(NetworkStream stream, Dictionary<string, string> headers, string body)
    {
        WidgetAction? action;
        try
        {
            action = JsonSerializer.Deserialize<WidgetAction>(body, Options);
        }
        catch (JsonException ex)
        {
            Log($"MOCK_BAD_JSON {ex.Message}");
            WriteResponse(stream, 400, "Bad Request", ErrorBody("bad-json", "请求体不是合法 JSON"));
            return;
        }

        if (action is null || string.IsNullOrWhiteSpace(action.ActionId))
        {
            WriteResponse(stream, 400, "Bad Request", ErrorBody("bad-action", "缺少 actionId"));
            return;
        }

        // 常量时间比较 token（逐字节异或累加），避免时序侧信道。
        if (!FixedTimeEquals(action.Token, _token))
        {
            Log($"MOCK_UNAUTHORIZED actionId={action.ActionId}");
            WriteResponse(stream, 401, "Unauthorized", ErrorBody("unauthorized", "token 无效"));
            return;
        }

        if (action.V != 1)
        {
            WriteResponse(stream, 400, "Bad Request", ErrorBody("bad-version", $"不支持的 v={action.V}"));
            return;
        }

        lock (Gate)
        {
            // 回执幂等：同一 actionId 再来，直接返回首次结果。
            if (AppliedActions.TryGetValue(action.ActionId, out var first))
            {
                Log($"MOCK_DUPLICATE actionId={action.ActionId} first={first.Status}");
                var duplicate = new ActionReceipt
                {
                    V = 1,
                    ActionId = action.ActionId,
                    Status = ActionStatus.Duplicate,
                    Revision = first.Revision,
                    FeedFingerprint = first.FeedFingerprint,
                    ServerTimeMs = Now(),
                };
                WriteResponse(stream, 200, "OK", JsonSerializer.Serialize(duplicate, Options));
                return;
            }

            var receipt = Evaluate(action);

            // busy 只是"现在忙，等会儿再来"，不能写进幂等表——
            // 否则客户端按同一 actionId 退避重试时会拿到 duplicate，测不到真正的落库。
            if (receipt.Status != ActionStatus.Busy)
            {
                AppliedActions[action.ActionId] = receipt;
            }

            Log($"MOCK_ACTION actionId={action.ActionId} item={action.ItemId} desired={action.Desired} status={receipt.Status}");
            WriteResponse(stream, 200, "OK", JsonSerializer.Serialize(receipt, Options));
        }
    }

    private static ActionReceipt Evaluate(WidgetAction action)
    {
        if (_mode == "reject")
        {
            return Receipt(action, ActionStatus.Rejected);
        }

        if (_busyRemaining > 0)
        {
            _busyRemaining--;
            Log($"MOCK_BUSY remaining={_busyRemaining}");
            return Receipt(action, ActionStatus.Busy);
        }

        if (action.Type != ActionType.ToggleTodo)
        {
            return Receipt(action, ActionStatus.Rejected);
        }

        if (!TryToggle(action.ItemId, action.Desired))
        {
            return Receipt(action, ActionStatus.Rejected);
        }

        WriteFeedFile();
        _revision++;

        return new ActionReceipt
        {
            V = 1,
            ActionId = action.ActionId,
            Status = ActionStatus.Applied,
            Revision = _revision,
            FeedFingerprint = CurrentFingerprint(),
            ServerTimeMs = Now(),
        };
    }

    private static ActionReceipt Receipt(WidgetAction action, ActionStatus status) => new()
    {
        V = 1,
        ActionId = action.ActionId,
        Status = status,
        Revision = _revision,
        FeedFingerprint = CurrentFingerprint(),
        ServerTimeMs = Now(),
    };

    /// <summary>在快照里模拟"把待办标记为完成/取消完成"。</summary>
    private static bool TryToggle(string itemId, bool desired)
    {
        if (_feedDocument is null)
        {
            return false;
        }

        var feedNode = _feedDocument.RootElement.GetProperty("feed");
        var todos = feedNode.GetProperty("todos").EnumerateArray().ToList();

        var index = todos.FindIndex(t => t.GetProperty("itemId").GetString() == itemId);
        if (index < 0)
        {
            // 已完成（desired=true 且列表里没有）→ 视为已经达成目标，幂等成功。
            return desired;
        }

        if (!desired)
        {
            // 取消完成：真实场景里它会从 todos 消失后重新出现；这里保持不动即为"未完成"。
            return true;
        }

        var remaining = todos.Where((_, i) => i != index).Select(t => t.GetRawText()).ToList();

        var feedJson = feedNode.GetRawText();
        var rebuilt = RebuildFeed(feedJson, remaining);
        if (rebuilt is null)
        {
            return false;
        }

        _feedDocument = JsonDocument.Parse($"{{\"v\":2,\"feed\":{rebuilt},\"layout\":{_feedDocument.RootElement.GetProperty("layout").GetRawText()}}}");
        return true;
    }

    /// <summary>
    /// 用字符串拼装重建 feed 的 todos 段：保持字段顺序不变，
    /// 只替换 <c>"todos": [...]</c> 那一段。够用且不引入 DOM 依赖。
    /// </summary>
    private static string? RebuildFeed(string feedJson, List<string> remainingTodos)
    {
        var start = feedJson.IndexOf("\"todos\"", StringComparison.Ordinal);
        if (start < 0)
        {
            return null;
        }

        var arrayStart = feedJson.IndexOf('[', start);
        if (arrayStart < 0)
        {
            return null;
        }

        var depth = 0;
        var arrayEnd = -1;
        for (var i = arrayStart; i < feedJson.Length; i++)
        {
            if (feedJson[i] == '[')
            {
                depth++;
            }
            else if (feedJson[i] == ']')
            {
                depth--;
                if (depth == 0)
                {
                    arrayEnd = i;
                    break;
                }
            }
        }

        if (arrayEnd < 0)
        {
            return null;
        }

        var items = remainingTodos.Count == 0
            ? string.Empty
            : "\n        " + string.Join(",\n        ", remainingTodos) + "\n      ";

        var rebuilt = feedJson[..(arrayStart + 1)] + items + feedJson[arrayEnd..];

        // 注意：mock 不重算 layout 的配额补位——那是主程序投影层的职责。
        // 真实主程序会重新 publish 整份 feed + layout；这里只保证 feed 变了、layout 仍可解析。
        return rebuilt;
    }

    // ------------------------------------------------------------------
    // outbox 消费（模拟主程序启动顺序的第 2 步）
    // ------------------------------------------------------------------

    private static void ConsumeOutbox()
    {
        var path = WidgetPaths.Outbox;
        if (!File.Exists(path))
        {
            Log("MOCK_OUTBOX none");
            return;
        }

        // 先改名再处理：抽屉只 append 原文件，主程序只处理改名后的文件，双方不抢写。
        var processing = Path.Combine(
            WidgetPaths.Root,
            $"outbox.processing.{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}");

        File.Move(path, processing);
        Log($"MOCK_OUTBOX_RENAMED {Path.GetFileName(processing)}");

        var applied = 0;
        var skipped = 0;

        foreach (var line in File.ReadAllLines(processing, Encoding.UTF8))
        {
            if (string.IsNullOrWhiteSpace(line))
            {
                continue;
            }

            try
            {
                var action = JsonSerializer.Deserialize<WidgetAction>(line, Options);
                if (action is null)
                {
                    skipped++;
                    continue;
                }

                if (AppliedActions.ContainsKey(action.ActionId))
                {
                    Log($"MOCK_OUTBOX_DUPLICATE actionId={action.ActionId}");
                    skipped++;
                    continue;
                }

                // outbox 里的动作没有有效 token（主程序已轮换）；回放时按已授权处理。
                var receipt = Evaluate(new WidgetAction
                {
                    ActionId = action.ActionId,
                    Token = _token,
                    Type = action.Type,
                    ItemId = action.ItemId,
                    OccurrenceKey = action.OccurrenceKey,
                    Desired = action.Desired,
                    ClientPid = action.ClientPid,
                });

                AppliedActions[action.ActionId] = receipt;
                applied++;
                Log($"MOCK_OUTBOX_APPLIED item={action.ItemId} desired={action.Desired} status={receipt.Status}");
            }
            catch (JsonException)
            {
                skipped++;
            }
        }

        File.Delete(processing);

        // 消费完清空乐观态（报告 §5.9.5 第 4 步）。
        var optimistic = WidgetPaths.Optimistic;
        if (File.Exists(optimistic))
        {
            File.WriteAllText(optimistic, "{}", new UTF8Encoding(false));
            Log("MOCK_OPTIMISTIC_CLEARED");
        }

        Log($"MOCK_OUTBOX_DONE applied={applied} skipped={skipped}");
    }

    // ------------------------------------------------------------------
    // 文件写入
    // ------------------------------------------------------------------

    private static JsonDocument? LoadFeed(string? path)
    {
        var candidates = new List<string>();

        if (!string.IsNullOrWhiteSpace(path))
        {
            candidates.Add(path);
        }

        candidates.Add(Path.Combine(AppContext.BaseDirectory, "feed.base.json"));
        candidates.Add(Path.Combine(Environment.CurrentDirectory, "fixtures", "feed.base.json"));
        candidates.Add(Path.Combine(Environment.CurrentDirectory, "..", "..", "..", "..", "fixtures", "feed.base.json"));

        foreach (var candidate in candidates)
        {
            try
            {
                var full = Path.GetFullPath(candidate);
                if (File.Exists(full))
                {
                    Log($"MOCK_FEED_SOURCE={full}");
                    return JsonDocument.Parse(File.ReadAllText(full, Encoding.UTF8));
                }
            }
            catch (Exception)
            {
                // 继续找下一个候选。
            }
        }

        Log("MOCK_FEED_SOURCE=builtin-empty");
        return JsonDocument.Parse("""
        {
          "v": 2,
          "feed": {
            "v": 2, "generatedAtUtcMs": 0, "day": "2026-12-01", "horizonHours": 4,
            "validUntilUtcMs": 0, "nextRecomputeAtUtcMs": 0,
            "sourceFingerprint": "mock-empty", "totalCandidates": 0,
            "exams": [], "schedules": [], "todos": []
          },
          "layout": { "slots": [], "quota": {}, "available": {}, "overflow": 0 }
        }
        """);
    }

    private static void WriteFeedFile()
    {
        if (_feedDocument is null)
        {
            return;
        }

        var payload = new StringBuilder();
        payload.Append("{\n  \"v\": 2,\n  \"feed\": ");
        payload.Append(_feedDocument.RootElement.GetProperty("feed").GetRawText());
        payload.Append(",\n  \"layout\": ");
        payload.Append(_feedDocument.RootElement.GetProperty("layout").GetRawText());
        payload.Append("\n}");

        WidgetPaths.WriteAtomic(WidgetPaths.Feed, payload.ToString());
    }

    private static void WriteEndpointFile(int port)
    {
        var endpoint = new EndpointInfo
        {
            V = 1,
            Port = port,
            Token = _token,
            Pid = Environment.ProcessId,
            StartedAtMs = Now(),
        };

        WidgetPaths.WriteAtomic(WidgetPaths.Endpoint, JsonSerializer.Serialize(endpoint, Json.Write));
        Log($"MOCK_ENDPOINT_WRITTEN port={port} pid={endpoint.Pid}");
    }

    private static void DeleteEndpointFile()
    {
        try
        {
            if (File.Exists(WidgetPaths.Endpoint))
            {
                File.Delete(WidgetPaths.Endpoint);
                Log("MOCK_ENDPOINT_DELETED");
            }
        }
        catch (Exception ex)
        {
            Log($"MOCK_ENDPOINT_DELETE_FAILED {ex.Message}");
        }
    }

    private static string CurrentFingerprint()
    {
        if (_feedDocument is null)
        {
            return "mock-empty";
        }

        var feed = _feedDocument.RootElement.GetProperty("feed");
        return feed.TryGetProperty("sourceFingerprint", out var value)
            ? value.GetString() ?? "mock-empty"
            : "mock-empty";
    }

    // ------------------------------------------------------------------
    // 工具
    // ------------------------------------------------------------------

    private static string NewToken()
    {
        // 32 字节 CSPRNG → base64url，与报告 §5.9.4 一致。
        var bytes = RandomNumberGenerator.GetBytes(32);
        return Convert.ToBase64String(bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=');
    }

    private static bool FixedTimeEquals(string? left, string right)
    {
        if (left is null)
        {
            return false;
        }

        var a = Encoding.UTF8.GetBytes(left);
        var b = Encoding.UTF8.GetBytes(right);

        if (a.Length != b.Length)
        {
            return false;
        }

        var diff = 0;
        for (var i = 0; i < a.Length; i++)
        {
            diff |= a[i] ^ b[i];
        }

        return diff == 0;
    }

    private static long Now() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    private static void WriteResponse(NetworkStream stream, int status, string reason, string json)
    {
        var body = Encoding.UTF8.GetBytes(json);
        var header = new StringBuilder();
        header.Append($"HTTP/1.1 {status} {reason}\r\n");
        header.Append("Content-Type: application/json; charset=utf-8\r\n");
        header.Append($"Content-Length: {body.Length}\r\n");
        header.Append("Connection: close\r\n\r\n");

        var head = Encoding.ASCII.GetBytes(header.ToString());
        stream.Write(head, 0, head.Length);
        stream.Write(body, 0, body.Length);
        stream.Flush();
    }

    private static string ErrorBody(string code, string message) =>
        JsonSerializer.Serialize(new Dictionary<string, string> { ["error"] = code, ["message"] = message }, Options);

    private static string? ReadOption(string[] args, string name)
    {
        var index = Array.IndexOf(args, name);
        return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
    }

    private static int ReadIntOption(string[] args, string name, int fallback)
    {
        var raw = ReadOption(args, name);
        return raw is not null && int.TryParse(raw, out var value) ? value : fallback;
    }

    private static void Log(string message) =>
        Console.WriteLine($"{DateTime.Now:HH:mm:ss.fff} {message}");
}
