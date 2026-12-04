using System.Text.Json.Serialization;

namespace StudyFlow.Widget.Bridge;

/// <summary>抽屉允许发出的动作类型。当前只开放待办勾选——其余动作无法在离线时安全回放。</summary>
public enum ActionType
{
    ToggleTodo = 0,
}

/// <summary>主程序回执状态（报告 §5.9.3）。</summary>
public enum ActionStatus
{
    /// <summary>已写库。抽屉清乐观态，等快照更新。</summary>
    Applied = 0,

    /// <summary>该 actionId 已处理过，或数据已是目标状态。幂等成功。</summary>
    Duplicate = 1,

    /// <summary>itemId 不存在 / 非待办 / 重复实例非法。抽屉撤销乐观态并提示"该事项已变化"。</summary>
    Rejected = 2,

    /// <summary>动作基于过期快照。抽屉重读快照后重试一次。</summary>
    Stale = 3,

    /// <summary>数据库被后台引擎占着。指数退避重试。</summary>
    Busy = 4,

    // ---- 以下为传输层状态，不是协议里的 status 值 ----

    /// <summary>未拿到 endpoint（主程序未运行）→ 写 outbox。</summary>
    Offline = 100,

    /// <summary>token 被拒（401）→ 视为离线，写 outbox，等主程序下次启动带新 token。</summary>
    Unauthorized = 101,

    /// <summary>连接失败 / 超时 / 5xx → 写 outbox。</summary>
    TransportError = 102,
}

/// <summary>上行请求体。字段名与 IPC 契约逐一对应。</summary>
public sealed class WidgetAction
{
    public int V { get; init; } = 1;

    /// <summary>一次性 UUID。重试必须复用同一个，回执幂等靠它。</summary>
    public string ActionId { get; init; } = Guid.NewGuid().ToString();

    public string Token { get; init; } = string.Empty;

    public ActionType Type { get; init; } = ActionType.ToggleTodo;

    public string ItemId { get; init; } = string.Empty;

    /// <summary>重复待办的完成键（civil date）。非重复项为 null。</summary>
    public string? OccurrenceKey { get; init; }

    public bool Desired { get; init; }
    public int? ExpectedRevision { get; init; }
    public string? AfterActionId { get; init; }
    public long? RequestedAtMs { get; init; }

    public int ClientPid { get; init; }

    /// <summary>构造一个不带 token 的动作；token 由 <see cref="IpcClient"/> 在发送前注入。</summary>
    public static WidgetAction ToggleTodo(string itemId, string? occurrenceKey, bool desired, int? expectedRevision = null, string? afterActionId = null) => new()
    {
        ActionId = Guid.NewGuid().ToString(),
        Type = ActionType.ToggleTodo,
        ItemId = itemId,
        OccurrenceKey = occurrenceKey,
        Desired = desired,
        ExpectedRevision = expectedRevision,
        AfterActionId = afterActionId,
        RequestedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
        ClientPid = Environment.ProcessId,
    };

    public WidgetAction WithToken(string token) => new()
    {
        V = V,
        ActionId = ActionId,
        Token = token,
        Type = Type,
        ItemId = ItemId,
        OccurrenceKey = OccurrenceKey,
        Desired = Desired,
        ExpectedRevision = ExpectedRevision,
        AfterActionId = AfterActionId,
        RequestedAtMs = RequestedAtMs,
        ClientPid = ClientPid,
    };
}

/// <summary>下行回执。</summary>
public sealed class ActionReceipt
{
    public int V { get; init; }
    public string ActionId { get; init; } = string.Empty;
    public ActionStatus Status { get; init; }
    public int? Revision { get; init; }
    public string? FeedFingerprint { get; init; }
    public long? ServerTimeMs { get; init; }

    /// <summary>传输层补充说明（不来自主程序）。</summary>
    [JsonIgnore]
    public string? Note { get; init; }
}

/// <summary><c>endpoint.json</c> 内容。主程序启动时写、正常退出时删。</summary>
public sealed class EndpointInfo
{
    public int V { get; init; }
    public int Port { get; init; }
    public string Token { get; init; } = string.Empty;
    public int Pid { get; init; }
    public long StartedAtMs { get; init; }

    public Uri BaseAddress => new($"http://127.0.0.1:{Port}/");
}

/// <summary>乐观态的一条：抽屉已经画成 desired，等主程序确认。</summary>
public sealed class OptimisticEntry
{
    public string ItemId { get; init; } = string.Empty;
    public string? OccurrenceKey { get; init; }
    public bool Desired { get; init; }
    public string ActionId { get; init; } = string.Empty;
    public long AtMs { get; init; }

    /// <summary>复合键：同一待办的重复实例按日期区分。</summary>
    public string Key => $"{ItemId}|{OccurrenceKey ?? string.Empty}";

    public static string MakeKey(string itemId, string? occurrenceKey) =>
        $"{itemId}|{occurrenceKey ?? string.Empty}";
}
