using System.IO;
using System.Text;
using System.Text.Json;

namespace StudyFlow.Widget.Bridge;

/// <summary>
/// 离线待发队列。抽屉**只追加**，主程序**只消费已改名的文件**——双方不写同一个文件。
///
/// <para>追加后立刻 <c>FlushFileBuffers</c>：进程被任务管理器杀掉也不丢这一行。
/// 这是"主程序完全退出时仍能勾选"的唯一保障。</para>
/// </summary>
public static class OutboxStore
{
    /// <summary>追加一条动作。返回是否成功落盘。</summary>
    public static bool Append(WidgetAction action, out string? error)
    {
        error = null;

        try
        {
            WidgetPaths.EnsureRoot();

            var line = JsonSerializer.Serialize(action, Models.Json.Options);

            using var stream = new FileStream(
                WidgetPaths.Outbox,
                FileMode.Append,
                FileAccess.Write,
                FileShare.Read);

            var bytes = new UTF8Encoding(false).GetBytes(line + "\n");
            stream.Write(bytes, 0, bytes.Length);
            stream.Flush(flushToDisk: true);

            return true;
        }
        catch (Exception ex)
        {
            error = $"{ex.GetType().Name}: {ex.Message}";
            return false;
        }
    }

    /// <summary>读取全部待发动作（只读，供自检与诊断用；正式流程里由主程序消费）。</summary>
    public static IReadOnlyList<WidgetAction> ReadAll()
    {
        var path = WidgetPaths.Outbox;
        if (!File.Exists(path))
        {
            return Array.Empty<WidgetAction>();
        }

        var list = new List<WidgetAction>();
        foreach (var line in File.ReadAllLines(path, Encoding.UTF8))
        {
            if (string.IsNullOrWhiteSpace(line))
            {
                continue;
            }

            try
            {
                var action = JsonSerializer.Deserialize<WidgetAction>(line, Models.Json.Options);
                if (action is not null)
                {
                    list.Add(action);
                }
            }
            catch (JsonException)
            {
                // 半截行（写入时被杀）跳过，不阻断其余动作。
            }
        }

        return list;
    }

    public static int Count() => ReadAll().Count;

    /// <summary>仅自检/证据脚本使用：清空队列。抽屉自身不调用。</summary>
    public static void ClearForTests()
    {
        var path = WidgetPaths.Outbox;
        if (File.Exists(path))
        {
            File.Delete(path);
        }
    }
}

/// <summary>
/// 乐观态：抽屉已经把某条待办画成"已完成/未完成"，但主程序还没确认。
/// 由抽屉写、主程序在消费 outbox 后清空（报告 §5.9.5 第 4 步）。
/// </summary>
public sealed class OptimisticStore
{
    private readonly Dictionary<string, OptimisticEntry> _entries = new(StringComparer.Ordinal);

    public IReadOnlyDictionary<string, OptimisticEntry> Entries => _entries;

    public bool IsEmpty => _entries.Count == 0;

    public void Load()
    {
        _entries.Clear();

        var path = WidgetPaths.Optimistic;
        if (!File.Exists(path))
        {
            return;
        }

        try
        {
            var json = File.ReadAllText(path, Encoding.UTF8);
            var parsed = JsonSerializer.Deserialize<Dictionary<string, OptimisticEntry>>(json, Models.Json.Options);
            if (parsed is null)
            {
                return;
            }

            foreach (var (key, entry) in parsed)
            {
                if (entry is not null)
                {
                    _entries[key] = entry;
                }
            }
        }
        catch (Exception)
        {
            // 乐观态是可再生的：读不出来就当没有，不影响正确性。
            _entries.Clear();
        }
    }

    public void Set(OptimisticEntry entry) => _entries[entry.Key] = entry;

    public void Remove(string itemId, string? occurrenceKey) =>
        _entries.Remove(OptimisticEntry.MakeKey(itemId, occurrenceKey));

    public void RemoveIfCurrent(string itemId, string? occurrenceKey, string actionId)
    {
        if (TryGet(itemId, occurrenceKey, out var current) && current.ActionId == actionId)
            Remove(itemId, occurrenceKey);
    }

    public bool TryGet(string itemId, string? occurrenceKey, out OptimisticEntry entry) =>
        _entries.TryGetValue(OptimisticEntry.MakeKey(itemId, occurrenceKey), out entry!);

    /// <summary>把当前状态写盘（原子写）。空集时写入 <c>{}</c> 而不是删文件，便于外部观察"已被清空"。</summary>
    public void Save()
    {
        try
        {
            WidgetPaths.EnsureRoot();
            var payload = JsonSerializer.Serialize(_entries, Models.Json.Write);
            WidgetPaths.WriteAtomic(WidgetPaths.Optimistic, payload);
        }
        catch (Exception)
        {
            // 写不进去时继续以内存态运行；下次勾选会再尝试。
        }
    }

    public string? ApplyReplayReceipts()
    {
        if (_entries.Count == 0) return null;
        var file = Path.Combine(WidgetPaths.Root, "outbox-receipts.json");
        if (!File.Exists(file)) return null;
        try
        {
            using var doc = JsonDocument.Parse(File.ReadAllText(file));
            var map = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var row in doc.RootElement.GetProperty("receipts").EnumerateArray())
            {
                var id = row.GetProperty("actionId").GetString();
                var status = row.GetProperty("status").GetString();
                if (id != null && status != null) map[id] = status;
            }
            var terminal = _entries
                .Where(pair => map.ContainsKey(pair.Value.ActionId)).ToList();
            if (terminal.Count == 0) return null;
            bool conflict = terminal.Any(pair => map[pair.Value.ActionId] is "stale" or "rejected");
            foreach (var pair in terminal) _entries.Remove(pair.Key);
            Save();
            return conflict ? "有离线操作未应用 · 事项已变化" : "离线操作已在本机保存";
        }
        catch (Exception ex) when (ex is IOException or JsonException or InvalidOperationException or KeyNotFoundException)
        {
            return null;
        }
    }

    public void Clear()
    {
        _entries.Clear();
        Save();
    }

    /// <summary>
    /// 用最新快照核对乐观态：状态已经在快照里体现的条目可以摘掉。
    /// 完成 → 该待办应从 todos 消失；取消完成 → 应重新出现。
    /// 这样即使主程序没来得及清 optimistic.json，抽屉也不会永远显示"待同步"。
    /// </summary>
    public int Reconcile(IEnumerable<Models.WidgetSlot> todos)
    {
        var present = new HashSet<string>(StringComparer.Ordinal);
        foreach (var slot in todos)
        {
            present.Add(OptimisticEntry.MakeKey(slot.ItemId, slot.OccurrenceKey));
        }

        var resolved = new List<string>();
        foreach (var (key, entry) in _entries)
        {
            var stillListed = present.Contains(key);

            // 期望"已完成"：快照里还当未完成列着 → 尚未生效，保留乐观态。
            // 期望"未完成"：快照里没有它 → 主程序还没跟上，保留乐观态。
            var satisfied = entry.Desired ? !stillListed : stillListed;
            if (satisfied)
            {
                resolved.Add(key);
            }
        }

        foreach (var key in resolved)
        {
            _entries.Remove(key);
        }

        if (resolved.Count > 0)
        {
            Save();
        }

        return resolved.Count;
    }
}
