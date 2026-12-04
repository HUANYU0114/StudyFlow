using System.IO;
using System.Security.AccessControl;
using System.Security.Principal;

namespace StudyFlow.Widget.Bridge;

/// <summary>
/// 主程序与抽屉共享目录的路径约定（报告 §5.9.2）。
/// <para>
/// <c>%LOCALAPPDATA%\StudyFlow\widget\</c> 下四个共享文件由主程序与抽屉分工写：
/// <c>feed.json</c>（主程序原子写）、<c>endpoint.json</c>（主程序写/删）、
/// <c>outbox.ndjson</c>（抽屉只追加）、<c>optimistic.json</c>（抽屉写，主程序清）。
/// 抽屉自有文件是 <c>drawer.config.json</c> 与 <c>drawer.log</c>，主程序不要碰。
/// </para>
/// <para>
/// 环境变量 <c>STUDYFLOW_WIDGET_DIR</c> 可整体改根，用于自检与证据采集时指向夹具目录，
/// 避免污染真实运行数据。正式运行时不要设置该变量。
/// </para>
/// </summary>
public static class WidgetPaths
{
    public const string RootOverrideVariable = "STUDYFLOW_WIDGET_DIR";

    private static string? _root;

    /// <summary>共享目录根。首次访问时解析并确保存在。</summary>
    public static string Root
    {
        get
        {
            if (_root is not null)
            {
                return _root;
            }

            var overridden = Environment.GetEnvironmentVariable(RootOverrideVariable);
            _root = !string.IsNullOrWhiteSpace(overridden)
                ? Path.GetFullPath(overridden)
                : Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "StudyFlow",
                    "widget");

            return _root;
        }
    }

    public static string Feed => Path.Combine(Root, "feed.json");

    public static string Endpoint => Path.Combine(Root, "endpoint.json");

    public static string Outbox => Path.Combine(Root, "outbox.ndjson");

    public static string Optimistic => Path.Combine(Root, "optimistic.json");

    public static string DrawerConfig => Path.Combine(Root, "drawer.config.json");

    public static string DrawerLog => Path.Combine(Root, "drawer.log");

    /// <summary>是否在使用夹具目录（自检/证据模式）。</summary>
    public static bool IsOverridden =>
        !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable(RootOverrideVariable));

    /// <summary>确保目录存在；顺带把 ACL 收紧到"仅当前用户"（失败只记录，不阻断）。</summary>
    public static string EnsureRoot(Action<string>? log = null)
    {
        var root = Root;
        if (!Directory.Exists(root))
        {
            Directory.CreateDirectory(root);
        }

        TightenAcl(root, log);
        return root;
    }

    /// <summary>
    /// 去掉继承、只留当前用户的完全控制。防的是"同机其他用户读 token 后冒充抽屉"。
    /// 域环境或权限不足时可能失败——那时只告警，不让抽屉起不来。
    /// </summary>
    private static void TightenAcl(string directory, Action<string>? log)
    {
        if (IsOverridden)
        {
            // 夹具目录通常在建在临时区，收紧 ACL 会干扰其他工具，跳过。
            return;
        }

        try
        {
            var info = new DirectoryInfo(directory);
            var security = info.GetAccessControl();

            security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);

            foreach (FileSystemAccessRule rule in security.GetAccessRules(true, false, typeof(NTAccount)))
            {
                security.RemoveAccessRule(rule);
            }

            var me = WindowsIdentity.GetCurrent().User;
            if (me is not null)
            {
                security.AddAccessRule(new FileSystemAccessRule(
                    me,
                    FileSystemRights.FullControl,
                    InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                    PropagationFlags.None,
                    AccessControlType.Allow));
            }

            info.SetAccessControl(security);
            log?.Invoke("共享目录 ACL 已收紧到当前用户");
        }
        catch (Exception ex)
        {
            log?.Invoke($"共享目录 ACL 收紧失败（不影响功能）：{ex.GetType().Name}: {ex.Message}");
        }
    }

    /// <summary>原子写文本：先写 .tmp 再 rename 覆盖。读取方要么看到旧文件，要么看到完整新文件。</summary>
    public static void WriteAtomic(string path, string content)
    {
        var directory = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
        {
            Directory.CreateDirectory(directory);
        }

        var tmp = path + ".tmp";
        using (var stream = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
        using (var writer = new StreamWriter(stream, new System.Text.UTF8Encoding(false)))
        {
            writer.Write(content);
            writer.Flush();
            stream.Flush(flushToDisk: true);
        }

        File.Move(tmp, path, overwrite: true);
    }
}
