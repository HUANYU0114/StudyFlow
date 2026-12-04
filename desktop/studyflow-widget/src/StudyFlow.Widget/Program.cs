using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using StudyFlow.Widget.Shell;

namespace StudyFlow.Widget;

/// <summary>
/// 进程入口。无 XAML，因此这里手工建立 WPF <see cref="Application"/> 与消息循环。
///
/// <para>单实例：命名互斥体 <c>Local\StudyFlow.Widget.Drawer</c>。第二个实例直接退出，
/// 不弹窗、不抢焦点——它是桌面组件，用户不该看到"已经有一个了"这种对话框。</para>
/// </summary>
internal static class Program
{
    private const string MutexName = @"Local\StudyFlow.Widget.Drawer";

    [STAThread]
    private static int Main(string[] args)
    {
        // 诊断与日志里有中文；控制台默认走系统代码页，显式切到 UTF-8 才不会乱码。
        try { Console.OutputEncoding = new System.Text.UTF8Encoding(false); } catch { }

        var options = AppOptions.Parse(args);

        // GUI 子系统进程默认没有控制台：--diag / --log-console 的输出会凭空消失。
        // 挂到父进程控制台上，从终端启动就能直接看到；双击启动时调用失败也无所谓。
        if (options.DiagnoseOnly || options.LogToConsole)
        {
            NativeMethods.AttachConsole(NativeMethods.ATTACH_PARENT_PROCESS);
        }

        // --version 在 AppOptions 里已归入 DiagnoseOnly，这里只留一条分支：
        // 之前两处各判一次 args.Contains("--version")，双击时会把同一份诊断打印两遍。
        if (options.DiagnoseOnly)
        {
            WriteDiagnostics(options);
            return 0;
        }

        // Normal launches must come from the main app. Isolated capture and
        // diagnostics remain available to engineering fixtures.
        if (options.OwnerProcessId is null && !options.AllowMultiple) return 3;
        using var owner = OpenOwner(options.OwnerProcessId);
        if (options.OwnerProcessId is not null && owner is null) return 3;

        Mutex? mutex = null;
        var ownsMutex = false;

        if (!options.AllowMultiple)
        {
            mutex = new Mutex(initiallyOwned: true, MutexName, out ownsMutex);
            if (!ownsMutex)
            {
                Console.Error.WriteLine("StudyFlow 抽屉已在运行，本次启动退出。");
                mutex.Dispose();
                return 2;
            }
        }

        System.Windows.Forms.Application.EnableVisualStyles();

        var app = new Application
        {
            ShutdownMode = ShutdownMode.OnExplicitShutdown,
        };

        DrawerApp? drawer = null;

        try
        {
            drawer = new DrawerApp(options);
            drawer.Initialize();

            app.Startup += (_, _) =>
            {
                if (owner is { HasExited: true }) { drawer.Exit(); return; }
                if (owner is not null)
                {
                    owner.Exited += (_, _) => app.Dispatcher.BeginInvoke(new Action(drawer.Exit));
                    owner.EnableRaisingEvents = true;
                }
                drawer.Show();
            };

            app.DispatcherUnhandledException += (_, e) =>
            {
                Console.Error.WriteLine($"抽屉未处理异常：{e.Exception}");
                e.Handled = true;
            };

            AppDomain.CurrentDomain.UnhandledException += (_, e) =>
                Console.Error.WriteLine($"抽屉致命异常：{e.ExceptionObject}");

            app.Run();
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"抽屉启动失败：{ex}");
            return 1;
        }
        finally
        {
            drawer?.Dispose();
            app.Shutdown();

            if (ownsMutex)
            {
                try
                {
                    mutex?.ReleaseMutex();
                }
                catch (ApplicationException)
                {
                    // 未持有时 Release 会抛，忽略。
                }
            }

            mutex?.Dispose();
        }
    }

    private static Process? OpenOwner(int? processId)
    {
        if (processId is null) return null;
        try { return Process.GetProcessById(processId.Value); }
        catch (ArgumentException) { return null; }
    }

    /// <summary>
    /// <c>--diag</c>：只打印探测结果，不建窗口。集成方排查"为什么不可见"时第一步就跑它。
    /// 打印完顺便落到 <c>--diag-out</c> 指定的文件（GUI 子系统没有 stdout，重定向抓不到）。
    /// </summary>
    private static void WriteDiagnostics(AppOptions options)
    {
        var original = Console.Out;
        var buffer = new System.IO.StringWriter();
        Console.SetOut(buffer);
        try
        {
            WriteDiagnosticsCore(options);
        }
        finally
        {
            Console.SetOut(original);
        }

        var text = buffer.ToString();
        Console.Write(text);

        if (!string.IsNullOrWhiteSpace(options.DiagOut))
        {
            try
            {
                var path = Path.GetFullPath(options.DiagOut!);
                var folder = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(folder))
                {
                    Directory.CreateDirectory(folder);
                }

                File.WriteAllText(path, text, new System.Text.UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine($"写诊断文件失败：{ex.Message}");
            }
        }
    }

    private static void WriteDiagnosticsCore(AppOptions options)
    {
        var assembly = typeof(Program).Assembly.GetName();
        Console.WriteLine("StudyFlow 桌面抽屉 · 环境探测");
        Console.WriteLine($"版本        = {assembly.Version}");
        Console.WriteLine($"进程        = {Environment.ProcessId}");
        Console.WriteLine($"OS(托管)    = {Environment.OSVersion}");

        var profile = OsProfile.Detect();
        Console.WriteLine($"OS(真实)    = {profile.DisplayName} · {profile.SkuName}");
        Console.WriteLine($"Build       = {profile.Build} (major {profile.Major}.{profile.Minor})");
        Console.WriteLine($"SKU         = 0x{profile.ProductType:X2}");
        Console.WriteLine($"桌面层策略  = {profile.Strategy}");
        Console.WriteLine($"判定依据    = {profile.StrategyReason}");

        var shell = NativeMethods.GetShellWindow();
        Console.WriteLine($"GetShellWindow = 0x{shell.ToInt64():X}");

        var probe = new DesktopWindowProbe();
        probe.Run();
        foreach (var line in probe.Lines)
        {
            Console.WriteLine(line);
        }

        Console.WriteLine($"数据目录    = {Bridge.WidgetPaths.Root}");
        Console.WriteLine($"命令行      = {string.Join(' ', Environment.GetCommandLineArgs().Skip(1))}");
    }
}
