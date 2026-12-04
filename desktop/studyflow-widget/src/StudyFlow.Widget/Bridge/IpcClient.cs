using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text.Json;

namespace StudyFlow.Widget.Bridge;

/// <summary>读取 <c>endpoint.json</c>。它是"主程序此刻在不在"的唯一判据。</summary>
public static class EndpointFile
{
    public static (EndpointInfo? Info, string? Error) TryRead() => TryRead(WidgetPaths.Endpoint);

    /// <summary>按指定路径读取（自检 / 多实例排查用，产品路径走无参重载）。</summary>
    public static (EndpointInfo? Info, string? Error) TryRead(string path)
    {
        if (!File.Exists(path))
        {
            return (null, "endpoint.json 不存在（主程序未运行或已正常退出）");
        }

        string text;
        try
        {
            text = File.ReadAllText(path, System.Text.Encoding.UTF8);
        }
        catch (Exception ex)
        {
            return (null, $"读取 endpoint.json 失败：{ex.Message}");
        }

        EndpointInfo? info;
        try
        {
            info = JsonSerializer.Deserialize<EndpointInfo>(text, Models.Json.Options);
        }
        catch (JsonException ex)
        {
            return (null, $"endpoint.json 解析失败：{ex.Message}");
        }

        if (info is null)
        {
            return (null, "endpoint.json 为空");
        }

        if (info.V != 1)
        {
            return (null, $"不支持的 endpoint 版本 {info.V}");
        }

        if (info.Port <= 0 || info.Port > 65535)
        {
            return (null, $"端口非法：{info.Port}");
        }

        if (string.IsNullOrWhiteSpace(info.Token) || info.Token.Length < 16)
        {
            return (null, "token 缺失或过短");
        }

        return (info, null);
    }

    /// <summary>主程序退出时应删除它；抽屉也能容忍残留（连接会被拒后回落离线）。</summary>
    public static bool Exists() => File.Exists(WidgetPaths.Endpoint);
}

/// <summary>
/// 上行客户端：把动作 POST 给主程序，拿回执。
///
/// <para>只连回环地址，且**显式禁用系统代理**——公司/校园网的代理设置会让
/// <c>127.0.0.1</c> 的请求拐到代理上去，表现为"连接被拒"，极难排查。</para>
/// </summary>
public sealed class IpcClient : IDisposable
{
    private static readonly TimeSpan RequestTimeout = TimeSpan.FromSeconds(5);

    private readonly HttpClient _http;

    public IpcClient()
    {
        var handler = new SocketsHttpHandler
        {
            UseProxy = false,
            AllowAutoRedirect = false,
            ConnectTimeout = TimeSpan.FromSeconds(3),
            PooledConnectionLifetime = TimeSpan.FromMinutes(2),
        };

        _http = new HttpClient(handler)
        {
            Timeout = RequestTimeout,
            BaseAddress = null,
        };

        _http.DefaultRequestHeaders.ExpectContinue = false;
    }

    /// <summary>发送一个动作。任何异常都被折叠成带状态的 <see cref="ActionReceipt"/>，绝不抛给调用方。</summary>
    public async Task<ActionReceipt> SendAsync(
        WidgetAction action,
        EndpointInfo endpoint,
        CancellationToken cancellationToken = default)
    {
        var payload = action.WithToken(endpoint.Token);
        var url = new Uri(endpoint.BaseAddress, "action");

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(RequestTimeout);

        try
        {
            // 自己序列化成字节再发：JsonContent 在算不出长度时会改用 chunked，
            // 而契约里主程序是按 Content-Length 读请求体的——那样会读到空 body。
            var json = JsonSerializer.SerializeToUtf8Bytes(payload, Models.Json.Options);

            using var request = new HttpRequestMessage(HttpMethod.Post, url)
            {
                Content = new ByteArrayContent(json),
            };
            request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json")
            {
                CharSet = "utf-8",
            };

            // 防 DNS rebinding：主程序会拒绝非 127.0.0.1 的 Host，这里主动写死。
            request.Headers.Host = $"127.0.0.1:{endpoint.Port}";

            using var response = await _http.SendAsync(request, timeout.Token).ConfigureAwait(false);

            if (response.StatusCode == HttpStatusCode.Unauthorized)
            {
                return Failed(action, ActionStatus.Unauthorized, "回执 401：token 被拒");
            }

            if (!response.IsSuccessStatusCode)
            {
                return Failed(action, ActionStatus.TransportError,
                    $"回执 HTTP {(int)response.StatusCode} {response.ReasonPhrase}");
            }

            var body = await response.Content.ReadAsStringAsync(timeout.Token).ConfigureAwait(false);
            var receipt = JsonSerializer.Deserialize<ActionReceipt>(body, Models.Json.Options);

            if (receipt is null)
            {
                return Failed(action, ActionStatus.TransportError, "回执为空");
            }

            if (!string.Equals(receipt.ActionId, action.ActionId, StringComparison.Ordinal))
            {
                return Failed(action, ActionStatus.TransportError,
                    $"回执 actionId 不匹配（期望 {action.ActionId}，收到 {receipt.ActionId}）");
            }

            return receipt;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (OperationCanceledException)
        {
            return Failed(action, ActionStatus.TransportError, "请求超时（5 秒）");
        }
        catch (HttpRequestException ex)
        {
            return Failed(action, ActionStatus.TransportError, $"连接失败：{ex.Message}");
        }
        catch (Exception ex)
        {
            return Failed(action, ActionStatus.TransportError, $"{ex.GetType().Name}: {ex.Message}");
        }
    }

    private static ActionReceipt Failed(WidgetAction action, ActionStatus status, string note) => new()
    {
        V = 1,
        ActionId = action.ActionId,
        Status = status,
        Note = note,
    };

    public void Dispose() => _http.Dispose();
}
