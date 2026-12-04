using System.Text.Json;
using System.Text.Json.Serialization;
using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.Models;

/// <summary>快照文件的一次读取结果。永远不抛异常，用状态码表达失败原因。</summary>
public enum FeedLoadStatus
{
    Ok = 0,
    Missing = 1,
    Unreadable = 2,
    Malformed = 3,
    UnsupportedVersion = 4,
    LayoutMissing = 5,
}

/// <summary>
/// <c>feed.json</c> 的一次快照。
/// 文件格式（主程序原子写，抽屉只读）：
/// <code>
/// { "v": 2, "feed": { …WidgetFeed… }, "layout": { …WidgetLayout… } }
/// </code>
/// 也接受裸 <c>WidgetFeed</c>（根对象即 feed）：此时 <see cref="WidgetLayout"/> 为 null，
/// 收起态仍可用（它只需要聚合信息），展开态显示"快照不完整"提示。
/// </summary>
public sealed class FeedDocument
{
    public FeedLoadStatus Status { get; init; }
    public string? Error { get; init; }
    public WidgetFeed? Feed { get; init; }
    public WidgetLayout? Layout { get; init; }

    /// <summary>本文件的实际读取时间（本地）。用于"数据截至"标注。</summary>
    public DateTimeOffset ReadAt { get; init; }

    public bool IsUsable => Status is FeedLoadStatus.Ok or FeedLoadStatus.LayoutMissing;

    public static FeedDocument Fail(FeedLoadStatus status, string error) => new()
    {
        Status = status,
        Error = error,
        ReadAt = DateTimeOffset.Now,
    };

    /// <summary>解析一份 feed.json 文本。纯函数，便于自检与单元测试。</summary>
    public static FeedDocument Parse(string json, DateTimeOffset readAt)
    {
        if (string.IsNullOrWhiteSpace(json))
        {
            return new FeedDocument
            {
                Status = FeedLoadStatus.Malformed,
                Error = "空文件",
                ReadAt = readAt,
            };
        }

        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(json, new JsonDocumentOptions
            {
                AllowTrailingCommas = false,
                CommentHandling = JsonCommentHandling.Disallow,
                MaxDepth = 32,
            });
        }
        catch (JsonException ex)
        {
            return new FeedDocument
            {
                Status = FeedLoadStatus.Malformed,
                Error = "JSON 解析失败：" + ex.Message,
                ReadAt = readAt,
            };
        }

        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
            {
                return new FeedDocument
                {
                    Status = FeedLoadStatus.Malformed,
                    Error = "根节点不是对象",
                    ReadAt = readAt,
                };
            }

            // 版本号在信封与 feed 两层都出现过，取先命中的那个。
            var version = ReadInt(root, "v")
                          ?? (root.TryGetProperty("feed", out var f0) ? ReadInt(f0, "v") : null);
            if (version is null)
            {
                return new FeedDocument
                {
                    Status = FeedLoadStatus.Malformed,
                    Error = "缺少版本号 v",
                    ReadAt = readAt,
                };
            }

            if (version != WidgetFeed.SupportedVersion)
            {
                return new FeedDocument
                {
                    Status = FeedLoadStatus.UnsupportedVersion,
                    Error = $"不支持的快照版本 {version}（本进程只认 {WidgetFeed.SupportedVersion}）",
                    ReadAt = readAt,
                };
            }

            var hasEnvelope = root.TryGetProperty("feed", out var feedElement);
            var feedJson = hasEnvelope ? feedElement.GetRawText() : root.GetRawText();

            WidgetFeed? feed;
            try
            {
                feed = JsonSerializer.Deserialize<WidgetFeed>(feedJson, Json.Options);
            }
            catch (JsonException ex)
            {
                return new FeedDocument
                {
                    Status = FeedLoadStatus.Malformed,
                    Error = "feed 反序列化失败：" + ex.Message,
                    ReadAt = readAt,
                };
            }

            if (feed is null)
            {
                return new FeedDocument
                {
                    Status = FeedLoadStatus.Malformed,
                    Error = "feed 为空",
                    ReadAt = readAt,
                };
            }

            WidgetLayout? layout = null;
            if (hasEnvelope && root.TryGetProperty("layout", out var layoutElement)
                && layoutElement.ValueKind == JsonValueKind.Object)
            {
                try
                {
                    layout = JsonSerializer.Deserialize<WidgetLayout>(layoutElement.GetRawText(), Json.Options);
                }
                catch (JsonException ex)
                {
                    return new FeedDocument
                    {
                        Status = FeedLoadStatus.Malformed,
                        Error = "layout 反序列化失败：" + ex.Message,
                        ReadAt = readAt,
                        Feed = feed,
                    };
                }
            }

            return new FeedDocument
            {
                Status = layout is null ? FeedLoadStatus.LayoutMissing : FeedLoadStatus.Ok,
                Error = layout is null ? "快照缺少 layout 段" : null,
                Feed = feed,
                Layout = layout,
                ReadAt = readAt,
            };
        }
    }

    private static int? ReadInt(JsonElement element, string name) =>
        element.TryGetProperty(name, out var value)
        && value.ValueKind == JsonValueKind.Number
        && value.TryGetInt32(out var parsed)
            ? parsed
            : null;
}

/// <summary>全进程共用的 JSON 选项，集中一处，避免各处口径不同。</summary>
public static class Json
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNameCaseInsensitive = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase, allowIntegerValues: true) },
        ReadCommentHandling = JsonCommentHandling.Disallow,
        AllowTrailingCommas = false,
    };

    /// <summary>写盘用的选项：缩进便于人工核对，中文不转义。</summary>
    public static readonly JsonSerializerOptions Write = new(Options)
    {
        WriteIndented = true,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };
}
