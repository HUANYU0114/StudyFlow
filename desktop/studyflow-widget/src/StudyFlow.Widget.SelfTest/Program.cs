using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using StudyFlow.Widget.Bridge;
using StudyFlow.Widget.Config;
using StudyFlow.Widget.Models;
using StudyFlow.Widget.Projection;
using StudyFlow.Widget.Shell;
using StudyFlow.Widget.Views;

namespace StudyFlow.Widget.SelfTest;

/// <summary>
/// 抽屉侧自检。不依赖 UI，因此可以在 CI/无桌面环境下跑。
///
/// <para>最重要的一组是 <see cref="TestGoldenParity"/>：拿 Dart 侧生成的
/// <c>text-golden.json</c> 逐条比对。抽屉重算文案是必需的（快照不能存成品字符串），
/// 而"两份实现在不同语言里算同一句话"必须被机械卡住，否则一定会漂。</para>
///
/// <para>输出 KEY=VALUE 行，末行 <c>CHECK_RESULT=PASS|FAIL</c>，与项目既有自检风格一致。</para>
/// </summary>
internal static class Program
{
    private static int _pass;
    private static int _fail;

    private static void Check(string key, bool ok, string detail = "")
    {
        if (ok)
        {
            _pass++;
            Console.WriteLine(detail.Length == 0 ? $"{key}=PASS" : $"{key}=PASS {detail}");
        }
        else
        {
            _fail++;
            Console.WriteLine(detail.Length == 0 ? $"{key}=FAIL" : $"{key}=FAIL {detail}");
        }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        // 中文断言说明要能在任何代码页的控制台里正确显示
        try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }
        if (args is ["--production-smoke"]) return ProductionSmoke().GetAwaiter().GetResult();
        var fixtures = ResolveFixtures(args);
        Console.WriteLine($"FIXTURES={fixtures}");

        // 文件类测试写到临时目录，绝不碰真实 %LOCALAPPDATA%。
        var temp = Path.Combine(Path.GetTempPath(), "sf-widget-selftest-" + Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(temp);
        Environment.SetEnvironmentVariable(WidgetPaths.RootOverrideVariable, temp);
        Console.WriteLine($"WIDGET_DIR={temp}");

        try
        {
            TestGoldenParity(fixtures);
            TestFeedParsing(fixtures);
            TestLayoutFidelity(fixtures);
            TestSlotSelection(fixtures);
            TestOptimisticReconcile();
            TestOutbox();
            TestEndpointFile();
            TestIpcIntegration(fixtures);
            TestOsProfile();
            TestGeometry();
            TestConfig();
            TestDrawerTransitionsAndAppearance();
        }
        finally
        {
            try
            {
                Directory.Delete(temp, recursive: true);
            }
            catch (Exception)
            {
                // 临时目录清理失败不影响结论。
            }
        }

        Console.WriteLine($"CHECK_PASS={_pass}");
        Console.WriteLine($"CHECK_FAIL={_fail}");
        Console.WriteLine(_fail == 0 ? "CHECK_RESULT=PASS" : "CHECK_RESULT=FAIL");
        return _fail == 0 ? 0 : 1;
    }

    private static async Task<int> ProductionSmoke()
    {
        var (endpoint, _) = EndpointFile.TryRead();
        var snapshot = FeedDocument.Parse(File.ReadAllText(WidgetPaths.Feed), DateTimeOffset.Now).Feed;
        var slot = snapshot?.Todos.FirstOrDefault(row => row.Revision is not null);
        if (endpoint is null || slot?.Revision is not int revision) return 2;
        using var client = new IpcClient();
        var action = WidgetAction.ToggleTodo(slot.ItemId, slot.OccurrenceKey, true, revision);
        var first = await client.SendAsync(action, endpoint);
        var replay = await client.SendAsync(action, endpoint);
        if (first.Status != ActionStatus.Applied || replay.Status != ActionStatus.Duplicate ||
            first.Revision != revision + 1) return 3;
        var refreshed = FeedDocument.Parse(File.ReadAllText(WidgetPaths.Feed), DateTimeOffset.Now).Feed;
        if (refreshed is null || refreshed.Todos.Any(row => row.ItemId == slot.ItemId)) return 4;
        Console.WriteLine("PRODUCTION_IPC_APPLIED_AND_DURABLE_REPLAY=PASS");
        return 0;
    }

    // ------------------------------------------------------------------
    // 1. 跨语言文案 parity
    // ------------------------------------------------------------------

    private static void TestGoldenParity(string fixtures)
    {
        var goldenPath = Path.Combine(fixtures, "text-golden.json");
        if (!File.Exists(goldenPath))
        {
            Check("A0_GOLDEN_PRESENT", false, goldenPath);
            return;
        }

        Check("A0_GOLDEN_PRESENT", true, goldenPath);

        using var document = JsonDocument.Parse(File.ReadAllText(goldenPath, Encoding.UTF8));
        var cases = document.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Check("A1_GOLDEN_CASES", cases.Count >= 15, $"cases={cases.Count}");

        var feeds = new Dictionary<string, WidgetFeed>(StringComparer.Ordinal);
        var totalSlots = 0;
        var matched = 0;
        var timeMismatch = new List<string>();
        var trailingMismatch = new List<string>();

        foreach (var testCase in cases)
        {
            var scenario = testCase.GetProperty("scenario").GetString() ?? string.Empty;
            var nowMs = testCase.GetProperty("nowMs").GetInt64();
            var now = DateTimeOffset.FromUnixTimeMilliseconds(nowMs);

            if (!feeds.TryGetValue(scenario, out var feed))
            {
                var path = Path.Combine(fixtures, $"feed.{scenario}.json");
                var parsed = FeedDocument.Parse(File.ReadAllText(path, Encoding.UTF8), now);
                if (parsed.Feed is null)
                {
                    Check($"A2_FEED_{scenario}", false, parsed.Error ?? string.Empty);
                    continue;
                }

                feed = parsed.Feed;
                feeds[scenario] = feed;
            }

            foreach (var expectation in testCase.GetProperty("slots").EnumerateArray())
            {
                totalSlots++;

                var kindName = expectation.GetProperty("kind").GetString() ?? string.Empty;
                var itemId = expectation.GetProperty("itemId").GetString() ?? string.Empty;
                var occurrence = expectation.TryGetProperty("occurrenceKey", out var occ) ? occ.GetString() : null;

                var slot = feed.Of(ParseKind(kindName))
                    .FirstOrDefault(s => s.ItemId == itemId && s.OccurrenceKey == occurrence);

                if (slot is null)
                {
                    // 时间推进后 Dart 侧已把它过滤掉（例如已结束）——不算不一致。
                    continue;
                }

                matched++;

                var expectedTime = expectation.GetProperty("time").GetString();
                var actualTime = SlotText.TimeLabel(slot, now);
                if (expectedTime != actualTime)
                {
                    timeMismatch.Add($"{scenario}/{itemId}@{now:HH:mm}: 期望「{expectedTime ?? "null"}」实得「{actualTime ?? "null"}」");
                }

                var expectedTrailing = expectation.GetProperty("trailing").GetString();
                var actualTrailing = SlotText.Trailing(slot, now);
                if (expectedTrailing != actualTrailing)
                {
                    trailingMismatch.Add($"{scenario}/{itemId}@{now:HH:mm}: 期望「{expectedTrailing ?? "null"}」实得「{actualTrailing ?? "null"}」");
                }
            }
        }

        Check("A2_GOLDEN_MATCHED", matched >= 40, $"matched={matched}/{totalSlots}");
        Check("A3_TIME_LABEL_PARITY", timeMismatch.Count == 0,
            timeMismatch.Count == 0 ? string.Empty : string.Join(" | ", timeMismatch.Take(4)));
        Check("A4_TRAILING_PARITY", trailingMismatch.Count == 0,
            trailingMismatch.Count == 0 ? string.Empty : string.Join(" | ", trailingMismatch.Take(4)));

        // 逐个已知文案的定点断言：证明 parity 不是"两边都空"造成的假通过。
        if (feeds.TryGetValue("base", out var baseFeed))
        {
            var now = DateTimeOffset.FromUnixTimeMilliseconds(1796088900000);

            var calc = baseFeed.Exams.First(s => s.ItemId == "e-calc");
            Check("A5_COUNTDOWN_HOURS_MINUTES", SlotText.Trailing(calc, now) == "4 小时 55 分钟",
                SlotText.Trailing(calc, now) ?? "null");

            var circuit = baseFeed.Exams.First(s => s.ItemId == "e-circuit");
            Check("A6_COUNTDOWN_DAYS", SlotText.Trailing(circuit, now) == "1 天",
                SlotText.Trailing(circuit, now) ?? "null");

            var monthEnd = new DateTimeOffset(new DateTime(2026, 12, 31, 23, 59, 0));
            var newYear = new WidgetSlot
            {
                Kind = WidgetKind.Exam,
                Day = "2026-12-31",
                StartsAtUtcMs = monthEnd.AddMinutes(61).ToUnixTimeMilliseconds(),
                Trailing = SlotTrailing.Countdown,
            };
            Check("A6B_COUNTDOWN_CIVIL_START_DATE", SlotText.Trailing(newYear, monthEnd) == "1 天");
            Check("A6C_COUNTDOWN_EXACT_HOUR", SlotText.Trailing(newYear, monthEnd.AddMinutes(1)) == "1 小时");

            var running = baseFeed.Schedules.First(s => s.ItemId == "s-running");
            Check("A7_IN_PROGRESS", SlotText.Trailing(running, now) == "进行中",
                SlotText.Trailing(running, now) ?? "null");

            Check("A8_CLOCK_RANGE", SlotText.TimeLabel(running, now) == "09:00–09:50",
                SlotText.TimeLabel(running, now) ?? "null");

            var todo = baseFeed.Todos.First(s => s.ItemId == "t-overdue");
            Check("A9_OVERDUE_BADGE", SlotText.Trailing(todo, now) == "逾期",
                SlotText.Trailing(todo, now) ?? "null");
            Check("A10_OVERDUE_TONE", SlotText.ToneOf(todo, now) == BadgeTone.Danger,
                SlotText.ToneOf(todo, now).ToString());

            var undated = baseFeed.Todos.FirstOrDefault(s => s.ItemId == "t-undated");
            if (undated is not null)
            {
                Check("A11_UNDATED_BADGE", SlotText.Trailing(undated, now) == "无截止",
                    SlotText.Trailing(undated, now) ?? "null");
            }

            var english = baseFeed.Exams.First(s => s.ItemId == "e-english");
            Check("A12_DATE_SHAPE", SlotText.TimeLabel(english, now) == "12-05",
                SlotText.TimeLabel(english, now) ?? "null");
        }
    }

    private static WidgetKind ParseKind(string name) => name switch
    {
        "exam" => WidgetKind.Exam,
        "schedule" => WidgetKind.Schedule,
        _ => WidgetKind.Todo,
    };

    // ------------------------------------------------------------------
    // 2. 快照解析
    // ------------------------------------------------------------------

    private static void TestFeedParsing(string fixtures)
    {
        var baseJson = File.ReadAllText(Path.Combine(fixtures, "feed.base.json"), Encoding.UTF8);
        var now = DateTimeOffset.Now;

        var full = FeedDocument.Parse(baseJson, now);
        Check("B1_ENVELOPE_OK", full.Status == FeedLoadStatus.Ok, full.Status.ToString());
        Check("B2_FEED_NOT_NULL", full.Feed is not null);
        Check("B3_LAYOUT_NOT_NULL", full.Layout is not null);
        Check("B4_TOTAL_CANDIDATES", full.Feed?.TotalCandidates == 13, $"{full.Feed?.TotalCandidates}");
        Check("B5_EXAMS_COUNT", full.Feed?.Exams.Count == 3, $"{full.Feed?.Exams.Count}");
        Check("B6_DAY", full.Feed?.Day == "2026-12-01", full.Feed?.Day ?? "null");
        Check("B7_COURSE_TERM", full.Feed?.CourseTermId == "term-2026a", full.Feed?.CourseTermId ?? "null");

        // 裸 feed（根对象即 feed）：layout 缺失，但收起态仍可用。
        using var document = JsonDocument.Parse(baseJson);
        var bare = document.RootElement.GetProperty("feed").GetRawText();
        var bareParsed = FeedDocument.Parse(bare, now);
        Check("B8_BARE_FEED_LAYOUT_MISSING", bareParsed.Status == FeedLoadStatus.LayoutMissing,
            bareParsed.Status.ToString());
        Check("B9_BARE_FEED_USABLE", bareParsed.IsUsable && bareParsed.Feed is not null);

        var wrongVersion = FeedDocument.Parse("{\"v\":99,\"feed\":{}}", now);
        Check("B10_VERSION_REJECTED", wrongVersion.Status == FeedLoadStatus.UnsupportedVersion,
            wrongVersion.Status.ToString());

        var malformed = FeedDocument.Parse("{ this is not json", now);
        Check("B11_MALFORMED", malformed.Status == FeedLoadStatus.Malformed, malformed.Status.ToString());

        var empty = FeedDocument.Parse(string.Empty, now);
        Check("B12_EMPTY", empty.Status == FeedLoadStatus.Malformed, empty.Status.ToString());

        var noVersion = FeedDocument.Parse("{\"exams\":[]}", now);
        Check("B13_NO_VERSION", noVersion.Status == FeedLoadStatus.Malformed, noVersion.Status.ToString());
    }

    // ------------------------------------------------------------------
    // 3. 裁剪结果忠实消费
    // ------------------------------------------------------------------

    private static void TestLayoutFidelity(string fixtures)
    {
        foreach (var (name, expectedSlots, expectedOverflow) in new[]
                 {
                     ("feed.base.json", 6, 7),
                     ("feed.after-sync.json", 6, 9),
                     ("feed.sparse.json", 1, 0),
                     ("feed.compact.json", 3, 10),
                 })
        {
            var parsed = FeedDocument.Parse(
                File.ReadAllText(Path.Combine(fixtures, name), Encoding.UTF8), DateTimeOffset.Now);

            var actualSlots = parsed.Layout?.Slots.Count ?? -1;
            var actualOverflow = parsed.Layout?.Overflow ?? -1;

            Check($"C_{name}_SLOTS", actualSlots == expectedSlots, $"期望 {expectedSlots} 实得 {actualSlots}");
            Check($"C_{name}_OVERFLOW", actualOverflow == expectedOverflow,
                $"期望 {expectedOverflow} 实得 {actualOverflow}");
            Check($"C_{name}_OVERFLOW_MATH", actualOverflow == (parsed.Feed?.TotalCount ?? 0) - actualSlots,
                $"{parsed.Feed?.TotalCount} - {actualSlots}");
        }

        // 分类顺序：slots 必须按 考试 → 日程 → 待办 分组，不能交叉。
        var baseDoc = FeedDocument.Parse(
            File.ReadAllText(Path.Combine(fixtures, "feed.base.json"), Encoding.UTF8), DateTimeOffset.Now);
        var kinds = baseDoc.Layout!.Slots.Select(s => (int)s.Kind).ToList();
        var monotonic = kinds.Zip(kinds.Skip(1), (a, b) => a <= b).All(x => x);
        Check("C_GROUP_ORDER", monotonic, string.Join(",", kinds));

        var quotaSum = baseDoc.Layout!.Quota.Values.Sum();
        Check("C_QUOTA_SUM", quotaSum == 6, $"sum={quotaSum}");
        Check("C_QUOTA_WITHIN_TOTAL", quotaSum <= 6 && baseDoc.Layout.Slots.Count == 6);

        static long At(int day, int hour) => new DateTimeOffset(
            new DateTime(2026, 12, day, hour, 0, 0, DateTimeKind.Local)).ToUnixTimeMilliseconds();
        var unordered = new[]
        {
            new WidgetSlot { ItemId = "dec5", Day = "2026-12-03", Band = 0, StartsAtUtcMs = At(5, 9) },
            new WidgetSlot { ItemId = "dec4-pm", Day = "2026-12-04", Band = 1, StartsAtUtcMs = At(4, 16) },
            new WidgetSlot { ItemId = "dec4-am", Day = "2026-12-04", Band = 1, StartsAtUtcMs = At(4, 9) },
            new WidgetSlot { ItemId = "date-only", Day = "2026-12-04", Band = 1 },
        };
        Check("C_EXAMS_IN_CHRONOLOGICAL_ORDER", SlotText.OrderExams(unordered)
            .Select(slot => slot.ItemId).SequenceEqual(["date-only", "dec4-am", "dec4-pm", "dec5"]));
    }

    // ------------------------------------------------------------------
    // 4. 行选取与乐观态
    // ------------------------------------------------------------------

    private static void TestSlotSelection(string fixtures)
    {
        var parsed = FeedDocument.Parse(
            File.ReadAllText(Path.Combine(fixtures, "feed.base.json"), Encoding.UTF8), DateTimeOffset.Now);

        var slots = parsed.Layout!.Slots;
        var togglable = slots.Count(s => s.CanToggle && s.Kind == WidgetKind.Todo);
        Check("D1_TOGGLE_ONLY_TODO", slots.Where(s => s.CanToggle).All(s => s.Kind == WidgetKind.Todo),
            $"可勾选 {togglable} 条");
        Check("D2_EXAM_NOT_TOGGLABLE", slots.Where(s => s.Kind != WidgetKind.Todo).All(s => !s.CanToggle));
        Check("D3_SOME_TOGGLE", togglable >= 1, $"{togglable}");
    }

    private static void TestOptimisticReconcile()
    {
        var store = new OptimisticStore();

        var completed = new OptimisticEntry
        {
            ItemId = "t-soon",
            OccurrenceKey = null,
            Desired = true,
            ActionId = "a1",
            AtMs = 0,
        };

        store.Set(completed);
        Check("E1_ENTRY_ADDED", store.Entries.Count == 1);
        Check("E2_KEY_FORMAT", completed.Key == "t-soon|", completed.Key);

        // 快照里已经没它了 → 完成已生效，乐观态应被摘掉。
        var resolved = store.Reconcile(Array.Empty<WidgetSlot>());
        Check("E3_RECONCILE_DESIRED_DONE", resolved == 1 && store.IsEmpty, $"resolved={resolved}");

        // 快照里还列着 → 完成尚未生效，乐观态保留。
        var stillThere = new WidgetSlot { Kind = WidgetKind.Todo, ItemId = "t-soon", Day = "2026-12-01" };
        store.Set(completed);
        var kept = store.Reconcile(new[] { stillThere });
        Check("E4_RECONCILE_KEEP", kept == 0 && store.Entries.Count == 1, $"kept={kept}");

        // 取消完成（desired=false）且快照里已重新出现 → 摘掉。
        var uncomplete = new OptimisticEntry
        {
            ItemId = "t-soon",
            Desired = false,
            ActionId = "a2",
            AtMs = 0,
        };
        store.Clear();
        store.Set(uncomplete);
        var resolved2 = store.Reconcile(new[] { stillThere });
        Check("E5_RECONCILE_UNCOMPLETE_DONE", resolved2 == 1 && store.IsEmpty, $"resolved={resolved2}");

        // 重复实例按 occurrenceKey 区分，不能互相覆盖。
        store.Clear();
        store.Set(new OptimisticEntry
        {
            ItemId = "t-daily",
            OccurrenceKey = "2026-12-01",
            Desired = true,
            ActionId = "a3",
            AtMs = 0,
        });
        store.Set(new OptimisticEntry
        {
            ItemId = "t-daily",
            OccurrenceKey = "2026-12-02",
            Desired = true,
            ActionId = "a4",
            AtMs = 0,
        });
        Check("E6_OCCURRENCE_DISTINCT", store.Entries.Count == 2, $"count={store.Entries.Count}");
    }

    // ------------------------------------------------------------------
    // 5. outbox 持久化
    // ------------------------------------------------------------------

    private static void TestOutbox()
    {
        OutboxStore.ClearForTests();

        var first = WidgetAction.ToggleTodo("t-soon", null, true);
        var second = WidgetAction.ToggleTodo("t-a", "2026-12-01", true);

        Check("F1_APPEND_1", OutboxStore.Append(first, out var e1), e1 ?? string.Empty);
        Check("F2_APPEND_2", OutboxStore.Append(second, out var e2), e2 ?? string.Empty);

        var all = OutboxStore.ReadAll();
        Check("F3_COUNT", all.Count == 2, $"{all.Count}");
        Check("F4_ACTION_ID_PRESERVED", all.Any(a => a.ActionId == first.ActionId));
        Check("F5_OCCURRENCE_PRESERVED", all.Any(a => a.OccurrenceKey == "2026-12-01"));
        Check("F6_TOKEN_NOT_PERSISTED", all.All(a => string.IsNullOrEmpty(a.Token)),
            "outbox 里不应出现 token");

        // 幂等重放：同一 actionId 再写一次，读出来是两条同 id 记录（主程序侧靠 applied_actions 去重）。
        OutboxStore.Append(first, out _);
        var replay = OutboxStore.ReadAll();
        Check("F7_REPLAY_DUPLICATE_ID", replay.Count(a => a.ActionId == first.ActionId) == 2,
            $"{replay.Count(a => a.ActionId == first.ActionId)}");

        OutboxStore.ClearForTests();
        Check("F8_CLEARED", OutboxStore.ReadAll().Count == 0);
    }

    // ------------------------------------------------------------------
    // 6. endpoint.json 校验
    // ------------------------------------------------------------------

    private static void TestEndpointFile()
    {
        WidgetPaths.EnsureRoot();

        var none = EndpointFile.TryRead();
        Check("G1_MISSING", none.Info is null && none.Error is not null, none.Error ?? string.Empty);

        WriteEndpoint("{\"v\":1,\"port\":52341,\"token\":\"abcdefghijklmnopqrstuvwx\",\"pid\":1234,\"startedAtMs\":1}");
        var good = EndpointFile.TryRead();
        Check("G2_VALID", good.Info is not null, good.Error ?? string.Empty);
        Check("G3_PORT", good.Info?.Port == 52341, $"{good.Info?.Port}");
        Check("G4_BASE_ADDRESS", good.Info?.BaseAddress.ToString() == "http://127.0.0.1:52341/",
            good.Info?.BaseAddress.ToString() ?? "null");

        WriteEndpoint("{\"v\":1,\"port\":0,\"token\":\"abcdefghijklmnopqrstuvwx\",\"pid\":1,\"startedAtMs\":1}");
        Check("G5_BAD_PORT", EndpointFile.TryRead().Info is null);

        WriteEndpoint("{\"v\":1,\"port\":1234,\"token\":\"short\",\"pid\":1,\"startedAtMs\":1}");
        Check("G6_SHORT_TOKEN", EndpointFile.TryRead().Info is null);

        WriteEndpoint("{\"v\":2,\"port\":1234,\"token\":\"abcdefghijklmnopqrstuvwx\",\"pid\":1,\"startedAtMs\":1}");
        Check("G7_BAD_VERSION", EndpointFile.TryRead().Info is null);

        WriteEndpoint("not json");
        Check("G8_MALFORMED", EndpointFile.TryRead().Info is null);

        if (File.Exists(WidgetPaths.Endpoint))
        {
            File.Delete(WidgetPaths.Endpoint);
        }
    }

    private static void WriteEndpoint(string json) =>
        File.WriteAllText(WidgetPaths.Endpoint, json, new UTF8Encoding(false));

    // ------------------------------------------------------------------
    // 7. 桌面层策略分支
    // ------------------------------------------------------------------

    private static void TestOsProfile()
    {
        var win11Pro = OsProfile.Choose(22631, 0x30);
        Check("H1_22631_PRO_SHELL_OWNER", win11Pro.Strategy == LayerStrategy.ShellOwner,
            $"{win11Pro.Strategy}");

        var win11Workstation = OsProfile.Choose(22631, 0xA1);
        Check("H2_22631_PRO_WORKSTATION", win11Workstation.Strategy == LayerStrategy.InsertBeforeDesktopView,
            $"{win11Workstation.Strategy}");

        var win11WorkstationN = OsProfile.Choose(22631, 0xA2);
        Check("H3_22631_PRO_WORKSTATION_N",
            win11WorkstationN.Strategy == LayerStrategy.InsertBeforeDesktopView,
            $"{win11WorkstationN.Strategy}");

        Check("H4_WIN11_22000", OsProfile.Choose(22000, 0x30).Strategy == LayerStrategy.ShellOwner);
        Check("H5_WIN11_26100", OsProfile.Choose(26100, 0x30).Strategy == LayerStrategy.ShellOwner);
        Check("H6_WIN10_19045", OsProfile.Choose(19045, 0x30).Strategy == LayerStrategy.WorkerWOwner);
        Check("H7_WIN10_10240", OsProfile.Choose(10240, 0x30).Strategy == LayerStrategy.WorkerWOwner);
        Check("H8_TOO_OLD", OsProfile.Choose(7601, 0x30).Strategy == LayerStrategy.FallbackBottom);

        var detected = OsProfile.Detect();
        Check("H9_DETECT_REASONABLE", detected.Build >= 10240, detected.ToString());
        Console.WriteLine($"H_DETECTED={detected}");
    }

    // ------------------------------------------------------------------
    // 8. 位置夹取
    // ------------------------------------------------------------------

    private static void TestGeometry()
    {
        var work = new MonitorArea(0, 0, 1920, 1040, 96);

        var inside = MonitorGeometry.Clamp(100, 100, 300, 200, work);
        Check("I1_INSIDE_UNCHANGED", inside is (100, 100, 300, 200), $"{inside}");

        var offRight = MonitorGeometry.Clamp(5000, 100, 300, 200, work);
        Check("I2_OFF_RIGHT_PULLED_IN", offRight.Left + offRight.Width <= work.Right, $"{offRight}");

        var offBottom = MonitorGeometry.Clamp(100, 5000, 300, 200, work);
        Check("I3_OFF_BOTTOM_PULLED_IN", offBottom.Top + offBottom.Height <= work.Bottom, $"{offBottom}");

        var negative = MonitorGeometry.Clamp(-500, -500, 300, 200, work);
        Check("I4_NEGATIVE_PULLED_IN", negative is { Left: >= 0, Top: >= 0 }, $"{negative}");

        var huge = MonitorGeometry.Clamp(0, 0, 5000, 5000, work);
        Check("I5_HUGE_CLAMPED", huge.Width <= work.Width && huge.Height <= work.Height, $"{huge}");

        // 第二块屏（主屏右侧，负坐标场景在垂直堆叠时出现）。
        var second = new MonitorArea(1920, 0, 3840, 1040, 144);
        var onSecond = MonitorGeometry.Clamp(2000, 300, 300, 200, second);
        Check("I6_SECOND_MONITOR", onSecond is (2000, 300, 300, 200), $"{onSecond}");

        var above = new MonitorArea(0, -1080, 1920, 0, 96);
        var onAbove = MonitorGeometry.Clamp(100, -900, 300, 200, above);
        Check("I7_NEGATIVE_ORIGIN_MONITOR", onAbove.Top >= above.Top, $"{onAbove}");

        Check("I8_SCALE", Math.Abs(second.Scale - 1.5) < 0.001, $"{second.Scale}");
    }

    // ------------------------------------------------------------------
    // 9. 配置编解码
    // ------------------------------------------------------------------

    private static void TestConfig()
    {
        var config = new DrawerConfig();

        Check("J1_DEFAULT_NO_POSITION", !config.TryGetPosition(out _, out _, out _));

        config.SetPositionPixels(1234, 567);
        Check("J2_PHYSICAL_PREFIX", config.Position == "px:1234,567", config.Position);
        Check("J3_PHYSICAL_ROUNDTRIP",
            config.TryGetPosition(out var x, out var y, out var physical)
            && x == 1234 && y == 567 && physical,
            $"{x},{y},{physical}");

        var legacy = new DrawerConfig { Position = "800,400" };
        Check("J4_LEGACY_DIP", legacy.TryGetPosition(out var lx, out var ly, out var lp)
            && lx == 800 && ly == 400 && !lp, $"{lx},{ly},{lp}");

        var broken = new DrawerConfig { Position = "garbage" };
        Check("J5_BROKEN_IGNORED", !broken.TryGetPosition(out _, out _, out _));

        var sanitized = new DrawerConfig
        {
            Width = 10,
            MaxHeight = 5000,
            BackgroundOpacity = 5,
            FontSize = 100,
            AccentColor = "not-a-color",
            LayerStrategy = "nonsense",
            ExpandDelayMs = -50,
        }.Sanitized();

        Check("J6_WIDTH_CLAMPED", sanitized.Width is >= 220 and <= 640, $"{sanitized.Width}");
        Check("J7_HEIGHT_CLAMPED", sanitized.MaxHeight is >= 200 and <= 900, $"{sanitized.MaxHeight}");
        Check("J8_OPACITY_CLAMPED", sanitized.BackgroundOpacity is >= 0.35 and <= 1.0, $"{sanitized.BackgroundOpacity}");
        Check("J9_FONT_CLAMPED", sanitized.FontSize is >= 11 and <= 20, $"{sanitized.FontSize}");
        Check("J10_ACCENT_FALLBACK", sanitized.AccentColor == new DrawerConfig().AccentColor, sanitized.AccentColor);
        Check("J11_STRATEGY_FALLBACK", sanitized.LayerStrategy == "auto", sanitized.LayerStrategy);
        Check("J12_DELAY_CLAMPED", sanitized.ExpandDelayMs == 0, $"{sanitized.ExpandDelayMs}");

        // 落盘往返
        var loaded = DrawerConfig.Load();
        Check("J13_LOAD_DEFAULTS", loaded.Width >= 220, $"{loaded.Width}");
        loaded.Save();
        var reloaded = DrawerConfig.Load();
        Check("J14_SAVE_ROUNDTRIP", reloaded.Width == loaded.Width, $"{reloaded.Width}");
    }

    // ------------------------------------------------------------------
    // 11. IPC 端到端：真的起一个模拟服务，把请求/鉴权/回执/离线/回放跑一遍
    // ------------------------------------------------------------------

    /// <summary>
    /// 这一组不是"解析 JSON"，而是真的建 TCP 连接、真的发 HTTP。
    /// 覆盖：正常落库 → 同 actionId 重放得到 duplicate → 错 token 得 401 →
    /// busy 退避重试 → 主程序不在时落 outbox → 下次启动回放。
    /// </summary>
    private static void TestIpcIntegration(string fixtures)
    {
        var serverDll = Path.Combine(AppContext.BaseDirectory, "StudyFlow.Widget.MockServer.dll");
        if (!File.Exists(serverDll))
        {
            Check("K0_MOCK_PRESENT", false, "同目录下没有模拟服务，跳过 IPC 集成组");
            return;
        }

        var feed = Path.Combine(fixtures, "feed.base.json");

        // WidgetPaths.Root 首次访问后就固定了，这里直接用它，不再改环境变量——
        // 否则 Bridge 层读的目录和模拟服务写的目录会不是同一个。
        var dir = WidgetPaths.Root;
        Directory.CreateDirectory(dir);

        var todo = ReadFirstTodoSlot(feed);
        if (todo is null)
        {
            Check("K0_HAS_TODO", false, "夹具里没有可勾选的待办");
            return;
        }

        Check("K0_HAS_TODO", true, todo.ItemId);

        Process? server = null;
        try
        {
            // ---- 正常链路 ----
            server = StartMock(serverDll, feed, dir, string.Empty);
            var (endpoint, endpointError) = WaitEndpoint(dir, TimeSpan.FromSeconds(25));
            Check("K1_ENDPOINT_READY", endpoint is not null,
                endpoint?.BaseAddress.ToString()
                ?? $"{endpointError}；目录={dir}；退出={server.HasExited}；输出={Log()}");

            if (endpoint is null)
            {
                return;
            }

            using var ipc = new IpcClient();
            var action = WidgetAction.ToggleTodo(todo.ItemId, todo.OccurrenceKey, true);

            var first = ipc.SendAsync(action, endpoint).GetAwaiter().GetResult();
            Check("K2_APPLIED", first.Status == ActionStatus.Applied, $"{first.Status} {first.Note}");

            // 同一个 actionId 再发一次：主程序有 applied_actions 表，必须回 duplicate。
            var replay = ipc.SendAsync(action, endpoint).GetAwaiter().GetResult();
            Check("K3_DUPLICATE", replay.Status == ActionStatus.Duplicate, $"{replay.Status} {replay.Note}");

            // 换一个 actionId，但把 token 改错：必须 401。
            var forged = new EndpointInfo
            {
                V = endpoint.V,
                Port = endpoint.Port,
                Token = "not-the-real-token",
                Pid = endpoint.Pid,
                StartedAtMs = endpoint.StartedAtMs,
            };
            var rejected = ipc.SendAsync(WidgetAction.ToggleTodo(todo.ItemId, todo.OccurrenceKey, true), forged)
                .GetAwaiter().GetResult();
            Check("K4_UNAUTHORIZED", rejected.Status == ActionStatus.Unauthorized, $"{rejected.Status} {rejected.Note}");

            // ---- 离线：主程序不在 ----
            KillServer(server);
            server = null;
            File.Delete(WidgetPaths.Endpoint);
            File.Delete(WidgetPaths.Optimistic);
            OutboxStore.ClearForTests();

            var dispatcher = new ActionDispatcher(ipc, new OptimisticStore());
            var offline = dispatcher.ToggleAsync(todo, false).GetAwaiter().GetResult();
            Check("K5_OFFLINE_OUTBOX", offline.Status == ActionStatus.Offline && offline.QueuedOffline,
                $"{offline.Status} queued={offline.QueuedOffline} {offline.Message}");
            Check("K6_OUTBOX_HAS_ONE", OutboxStore.Count() == 1, $"{OutboxStore.Count()}");
            Check("K7_OPTIMISTIC_PENDING", File.Exists(WidgetPaths.Optimistic),
                "离线勾选要先落乐观态，界面才不会回弹");

            // ---- 回放：主程序回来了，且带 --consume-outbox ----
            server = StartMock(serverDll, feed, dir, "--consume-outbox");
            WaitEndpoint(dir, TimeSpan.FromSeconds(25));
            Thread.Sleep(700);   // 让服务把 outbox 处理完

            var leftovers = Directory.GetFiles(dir, "outbox*");
            var pending = leftovers.Where(p => p.EndsWith("outbox.ndjson", StringComparison.Ordinal)).ToArray();
            Check("K8_OUTBOX_REPLAYED", pending.Length == 0,
                string.Join(",", leftovers.Select(Path.GetFileName)));
            var reloadedOptimistic = new OptimisticStore();
            reloadedOptimistic.Load();
            Check("K9_OPTIMISTIC_CLEARED", reloadedOptimistic.IsEmpty,
                $"剩余 {reloadedOptimistic.Entries.Count} 条");

            // ---- busy 退避 ----
            KillServer(server);
            server = null;
            server = StartMock(serverDll, feed, dir, "--mode busy --busy-count 1");
            var (busyEndpoint, _) = WaitEndpoint(dir, TimeSpan.FromSeconds(25));
            if (busyEndpoint is not null)
            {
                var busyDispatcher = new ActionDispatcher(ipc, new OptimisticStore(), message =>
                {
                    lock (ServerLog) { ServerLog.AppendLine("dispatch: " + message); }
                });
                var started = Environment.TickCount64;
                var busyOutcome = busyDispatcher.ToggleAsync(todo, true).GetAwaiter().GetResult();
                var elapsed = Environment.TickCount64 - started;
                Check("K10_BUSY_THEN_APPLIED",
                    busyOutcome.IsSuccess,
                    $"{busyOutcome.Status} 耗时={elapsed}ms 说明={busyOutcome.Message} 日志={Log()}");
                // 第一次 busy 后按 1s 退避，总耗时应 ≥ 1s，且不该久到离谱。
                Check("K11_BACKOFF_WAITED", elapsed >= 900 && elapsed < 6000, $"{elapsed}ms");
            }
            else
            {
                Check("K10_BUSY_THEN_APPLIED", false, "busy 模式的服务没起来");
            }
        }
        finally
        {
            KillServer(server);
        }
    }

    private static string Log()
    {
        lock (ServerLog)
        {
            return ServerLog.ToString().Replace("\r", string.Empty).Replace("\n", " | ").Trim();
        }
    }

    private static string Tail(StringBuilder builder)
    {
        lock (builder)
        {
            var text = builder.ToString().Trim();
            return text.Length <= 300 ? text : text[^300..];
        }
    }

    private static WidgetSlot? ReadFirstTodoSlot(string feedPath)
    {
        try
        {
            var document = FeedDocument.Parse(File.ReadAllText(feedPath, Encoding.UTF8), DateTimeOffset.Now);
            return document.Layout?.Slots.FirstOrDefault(s => s.Kind == WidgetKind.Todo && s.CanToggle);
        }
        catch (Exception)
        {
            return null;
        }
    }

    private static readonly StringBuilder ServerLog = new();

    private static Process StartMock(string serverDll, string feed, string widgetDir, string extra)
    {
        // 上一个服务被强杀时 endpoint.json 会留在原地，指向已经死掉的端口。
        // 不清掉它，WaitEndpoint 会立刻拿到一个连不上的旧端点。
        try
        {
            File.Delete(Path.Combine(widgetDir, "endpoint.json"));
        }
        catch (Exception)
        {
            // 删不掉也不影响后面覆盖写。
        }

        var host = Environment.ProcessPath;
        if (string.IsNullOrWhiteSpace(host) || !host.EndsWith("dotnet.exe", StringComparison.OrdinalIgnoreCase))
        {
            host = "dotnet";
        }

        var info = new ProcessStartInfo
        {
            FileName = host,
            Arguments = $"\"{serverDll}\" --feed \"{feed}\" --widget-dir \"{widgetDir}\" {extra}",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };

        lock (ServerLog) { ServerLog.Clear(); }

        var process = Process.Start(info) ?? throw new InvalidOperationException("模拟服务启动失败");        process.OutputDataReceived += (_, e) =>
        {
            if (e.Data is not null) { lock (ServerLog) { ServerLog.AppendLine(e.Data); } }
        };
        process.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is not null) { lock (ServerLog) { ServerLog.AppendLine("[err] " + e.Data); } }
        };
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        return process;
    }

    private static void KillServer(Process? process)
    {
        if (process is null || process.HasExited)
        {
            return;
        }

        try
        {
            process.Kill(entireProcessTree: true);
            process.WaitForExit(3000);
        }
        catch (Exception)
        {
            // 进程可能已经自己退出了。
        }
    }

    private static (EndpointInfo? Info, string? Error) WaitEndpoint(string widgetDir, TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow + timeout;
        var path = Path.Combine(widgetDir, "endpoint.json");

        while (DateTime.UtcNow < deadline)
        {
            if (File.Exists(path))
            {
                // 文件刚出现时可能还没写完：解析失败不算结论，下一轮再读。
                // 注意按显式路径读，不走 WidgetPaths —— 静态缓存可能还指着上一个测试目录。
                var (info, _) = EndpointFile.TryRead(path);
                if (info is not null)
                {
                    return (info, null);
                }
            }

            Thread.Sleep(100);
        }

        return (null, $"{timeout.TotalSeconds:F0}s 内没等到可用的 endpoint.json");
    }

    // ------------------------------------------------------------------
    // 12. 主程序保存的抽屉外观不覆盖窗口位置和固定状态
    // ------------------------------------------------------------------

    private static void TestDrawerTransitionsAndAppearance()
    {
        var application = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var appearancePath = Path.Combine(WidgetPaths.Root, "drawer.appearance.json");
        var config = new DrawerConfig
        {
            ExpandDelayMs = 1,
            CollapseDelayMs = 1,
            ExpandAnimationMs = 65,
            CollapseAnimationMs = 65,
        };
        WidgetPaths.WriteAtomic(appearancePath, JsonSerializer.Serialize(config, Json.Write));

        using var drawer = new DrawerApp(AppOptions.Parse(["--allow-multiple"]));
        drawer.Initialize();
        drawer.Show();
        Pump(140);
        var window = application.Windows.OfType<DrawerWindow>().Single();
        var frame = (Border)window.Content;
        var panels = (Grid)frame.Child;
        var compact = (Grid)panels.Children[0];
        var expanded = (Grid)panels.Children[1];
        var compactWidth = window.ActualWidth;
        var compactHeight = window.ActualHeight;

        var originalRect = MonitorGeometry.GetWindowRect(new WindowInteropHelper(window).Handle);
        Check("L0_COMPACT_CONFIGURED_WIDTH", Math.Abs(compactWidth - config.Width) < 1);
        Check("L0_NO_PIN_CONTROLS", !Descendants(panels).OfType<Button>()
            .Any(button => button.ToolTip is string title && title.Contains("固定展开")));

        void Hover(bool enter) => window.RaiseEvent(new MouseEventArgs(Mouse.PrimaryDevice, 0)
        {
            RoutedEvent = enter ? Mouse.MouseEnterEvent : Mouse.MouseLeaveEvent,
        });

        var cycles = 0;
        var animatedFrames = false;
        for (var i = 0; i < 20; i++)
        {
            Hover(true);
            Pump(30);
            animatedFrames |= compact.IsVisible && expanded.IsVisible;
            if (Math.Abs(window.ActualWidth - compactWidth) > 1 ||
                MonitorGeometry.GetWindowRect(new WindowInteropHelper(window).Handle).Left != originalRect.Left) break;
            Pump(85);
            if (compact.IsVisible || !expanded.IsVisible || expanded.Opacity != 1 ||
                Math.Abs(window.ActualWidth - config.Width) > 2) break;
            Hover(false);
            Pump(115);
            if (!compact.IsVisible || compact.Opacity != 1 || expanded.IsVisible ||
                Math.Abs(window.ActualWidth - compactWidth) > 2 ||
                Math.Abs(window.ActualHeight - compactHeight) > 2 ||
                MonitorGeometry.GetWindowRect(new WindowInteropHelper(window).Handle) != originalRect) break;
            cycles++;
        }
        Check("L1_DRAWER_20_CYCLES", cycles == 20, $"cycles={cycles} systemMotion={SystemParameters.ClientAreaAnimation}");
        Check("L5_ANIMATION_CLOCK", !SystemParameters.ClientAreaAnimation || animatedFrames);

        if (cycles == 20) Hover(true);
        Pump(22);
        config.BackgroundOpacity = 0.42;
        config.DarkMode = true;
        config.Width = 390;
        config.MaxHeight = 240;
        config.FontSize = 18;
        config.CornerRadius = 22;
        config.AccentColor = "#248A62";
        config.EnableShadow = true;
        config.LockPosition = true;
        WidgetPaths.WriteAtomic(appearancePath, JsonSerializer.Serialize(config, Json.Write));
        Pump(300);
        Check("L2_LIVE_APPEARANCE",
            application.Windows.OfType<DrawerWindow>().Single() == window &&
            expanded.IsVisible && Math.Abs(window.ActualWidth - 390) <= 2 &&
            window.ActualHeight <= 240 &&
            ((SolidColorBrush)frame.Background).Color == Color.FromArgb(107, 29, 26, 39) &&
            frame.CornerRadius.TopLeft == 22 && frame.Effect is not null);
        void Press(MouseButtonState expected)
        {
            window.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice, 0, MouseButton.Left)
            {
                RoutedEvent = expected == MouseButtonState.Pressed
                    ? UIElement.PreviewMouseLeftButtonDownEvent : UIElement.PreviewMouseLeftButtonUpEvent,
            });
        }
        Press(MouseButtonState.Pressed);
        Check("L2_LOCK_REJECTS_DRAG_CAPTURE", !window.IsMouseCaptured);
        Press(MouseButtonState.Released);
        if (expanded.IsVisible) Hover(false);
        Pump(135);
        var brand = Descendants(compact).OfType<TextBlock>().First();
        Check("L3_COMPACT_STYLE_PERSISTS",
            compact.IsVisible && compact.Opacity == 1 && brand.FontSize == 18 &&
            ((SolidColorBrush)brand.Foreground).Color == Color.FromRgb(36, 138, 98));

        var persisted = new DrawerConfig();
        persisted.SetPositionPixels(31, 42);
        persisted.ApplyAppearance(config);
        persisted.Save();
        var reloaded = DrawerConfig.Load();
        Check("L3_LOCK_ROUNDTRIP_PRESERVES_ANCHOR", reloaded.LockPosition &&
            reloaded.TryGetPosition(out var x, out var y, out var physical) && x == 31 && y == 42 && physical);

        File.WriteAllText(Path.Combine(WidgetPaths.Root, "disable.request"), "");
        Pump(240);
        Check("L4_DRAWER_SHUTDOWN_REQUEST",
            application.Windows.OfType<DrawerWindow>().Count() == 0 &&
            !File.Exists(Path.Combine(WidgetPaths.Root, "disable.request")));
    }

    private static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            yield return child;
            foreach (var descendant in Descendants(child)) yield return descendant;
        }
    }

    private static void Pump(int milliseconds)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(milliseconds) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            frame.Continue = false;
        };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }

    // ------------------------------------------------------------------
    // 定位夹具目录
    // ------------------------------------------------------------------

    private static string ResolveFixtures(string[] args)
    {
        if (args.Length > 0 && Directory.Exists(args[0]))
        {
            return Path.GetFullPath(args[0]);
        }

        var current = new DirectoryInfo(AppContext.BaseDirectory);
        while (current is not null)
        {
            var candidate = Path.Combine(current.FullName, "fixtures");
            if (File.Exists(Path.Combine(candidate, "text-golden.json")))
            {
                return candidate;
            }

            var sibling = Path.Combine(current.FullName, "..", "fixtures");
            if (File.Exists(Path.Combine(sibling, "text-golden.json")))
            {
                return Path.GetFullPath(sibling);
            }

            current = current.Parent;
        }

        return Path.GetFullPath("fixtures");
    }
}
