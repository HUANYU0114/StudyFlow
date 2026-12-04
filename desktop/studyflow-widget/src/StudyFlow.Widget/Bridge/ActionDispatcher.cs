using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.Bridge;

/// <summary>一次勾选动作的最终归宿。</summary>
public sealed record DispatchOutcome(
    ActionStatus Status,
    bool QueuedOffline,
    string Message)
{
    public bool IsSuccess => Status is ActionStatus.Applied or ActionStatus.Duplicate;

    /// <summary>是否需要把界面恢复原状（动作没落地）。</summary>
    public bool IsRollback => Status is ActionStatus.Rejected or ActionStatus.Stale || !QueuedOffline && !IsSuccess;
}

/// <summary>
/// 勾选待办的完整流程：先改界面（乐观），再尝试落库，失败就排进 outbox。
///
/// <para>顺序不能颠倒：先写乐观态再发请求，用户点下去就是即时反馈；即使抽屉随后被
/// 杀掉，<c>optimistic.json</c> 也会告诉下一次启动"这条已勾、待同步"。</para>
///
/// <para>重试纪律：<c>busy</c> 按 1s / 2s / 4s 退避，最多 3 次；<b>复用同一个 actionId</b>，
/// 这样即使前一次其实已经落库，主程序的 <c>applied_actions</c> 会给出 <c>duplicate</c>，
/// 不会产生二次副作用。</para>
/// </summary>
public sealed class ActionDispatcher
{
    private static readonly TimeSpan[] Backoff =
    {
        TimeSpan.FromSeconds(1),
        TimeSpan.FromSeconds(2),
        TimeSpan.FromSeconds(4),
    };

    private readonly IpcClient _ipc;
    private readonly OptimisticStore _optimistic;
    private readonly Action<string> _log;

    public ActionDispatcher(IpcClient ipc, OptimisticStore optimistic, Action<string>? log = null)
    {
        _ipc = ipc;
        _optimistic = optimistic;
        _log = log ?? (_ => { });
    }

    /// <summary>最近一次动作的结局，供界面显示"待同步 / 已失效"。</summary>
    public DispatchOutcome? LastOutcome { get; private set; }

    public event EventHandler<DispatchOutcome>? Completed;

    public async Task<DispatchOutcome> ToggleAsync(
        WidgetSlot slot,
        bool desired,
        CancellationToken cancellationToken = default)
    {
        _optimistic.TryGet(slot.ItemId, slot.OccurrenceKey, out var previous);
        var action = WidgetAction.ToggleTodo(slot.ItemId, slot.OccurrenceKey, desired, slot.Revision, previous?.ActionId);

        // ① 乐观态先落盘
        var entry = new OptimisticEntry
        {
            ItemId = slot.ItemId,
            OccurrenceKey = slot.OccurrenceKey,
            Desired = desired,
            ActionId = action.ActionId,
            AtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
        };
        _optimistic.Set(entry);
        _optimistic.Save();

        // ② 主程序在不在？
        var (endpoint, endpointError) = EndpointFile.TryRead();
        if (endpoint is null)
        {
            var queued = Enqueue(action, endpointError ?? "主程序未运行");
            return Publish(new DispatchOutcome(ActionStatus.Offline, queued.Queued,
                queued.Queued ? "主程序未运行，已排队" : $"排队失败：{queued.Error}"));
        }

        // ③ 发送 + busy 退避
        var receipt = await _ipc.SendAsync(action, endpoint, cancellationToken);

        for (var attempt = 0; receipt.Status == ActionStatus.Busy && attempt < Backoff.Length; attempt++)
        {
            _log($"主程序忙，{Backoff[attempt].TotalMilliseconds:0}ms 后重试（第 {attempt + 1} 次）");
            await Task.Delay(Backoff[attempt], cancellationToken);
            receipt = await _ipc.SendAsync(action, endpoint, cancellationToken);
        }

        switch (receipt.Status)
        {
            case ActionStatus.Applied:
            case ActionStatus.Duplicate:
                _optimistic.RemoveIfCurrent(slot.ItemId, slot.OccurrenceKey, action.ActionId);
                _optimistic.Save();
                _log($"动作 {receipt.Status.ToString().ToLowerInvariant()}：{slot.ItemId} desired={desired} revision={receipt.Revision}");
                return Publish(new DispatchOutcome(receipt.Status, false,
                    receipt.Status == ActionStatus.Duplicate ? "本机已保存（重复请求已合并）" : "本机已保存"));

            case ActionStatus.Rejected:
                // 事项已变化：撤销乐观态，界面回到真实状态。
                _optimistic.RemoveIfCurrent(slot.ItemId, slot.OccurrenceKey, action.ActionId);
                _optimistic.Save();
                _log($"动作被拒绝：{slot.ItemId}（{receipt.Note ?? "主程序拒绝"}）");
                return Publish(new DispatchOutcome(ActionStatus.Rejected, false, "该事项已变化，请刷新后重试"));

            case ActionStatus.Stale:
                // 基于过期快照：保留乐观态与 actionId，等上层重读快照后重试一次。
                _optimistic.RemoveIfCurrent(slot.ItemId, slot.OccurrenceKey, action.ActionId);
                _optimistic.Save();
                return Publish(new DispatchOutcome(ActionStatus.Stale, false, "事项已变化，请核对更新后的快照"));

            case ActionStatus.Busy:
                _log("主程序持续忙，转入离线队列");
                break;

            case ActionStatus.Unauthorized:
            case ActionStatus.TransportError:
            case ActionStatus.Offline:
                _log($"传输失败（{receipt.Status}）：{receipt.Note}");
                break;
        }

        // ④ 落不进队列就保留乐观态并如实报告
        var fallback = Enqueue(action, receipt.Note ?? receipt.Status.ToString());
        return Publish(new DispatchOutcome(receipt.Status, fallback.Queued,
            fallback.Queued ? "已排队，等主程序启动后回放" : $"排队失败：{fallback.Error}"));
    }

    private (bool Queued, string? Error) Enqueue(WidgetAction action, string reason)
    {
        var ok = OutboxStore.Append(action, out var error);
        _log(ok
            ? $"已写入 outbox：{action.ItemId} desired={action.Desired} actionId={action.ActionId}（原因：{reason}）"
            : $"写入 outbox 失败：{error}（原因：{reason}）");

        return (ok, error);
    }

    private DispatchOutcome Publish(DispatchOutcome outcome)
    {
        LastOutcome = outcome;
        Completed?.Invoke(this, outcome);
        return outcome;
    }
}
