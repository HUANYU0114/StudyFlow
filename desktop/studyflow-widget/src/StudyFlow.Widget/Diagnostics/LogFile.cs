using System.IO;
using System.Text;
using StudyFlow.Widget.Bridge;

namespace StudyFlow.Widget.Diagnostics;

/// <summary>
/// 极简文件日志。抽屉是长驻进程，出问题时唯一能拿到的现场就是这份日志。
///
/// <para>纪律：单文件上限 1 MB，超过就滚动成 <c>drawer.1.log</c>（只留一代）。
/// 不写任何 token、账号、图片内容——只写事件名与计数。</para>
/// </summary>
public sealed class LogFile : IDisposable
{
    private const long MaxBytes = 1024 * 1024;

    private readonly object _gate = new();
    private readonly string _path;
    private readonly bool _echo;
    private StreamWriter? _writer;
    private bool _disposed;

    public LogFile(string? path = null, bool echoToConsole = false)
    {
        _path = path ?? WidgetPaths.DrawerLog;
        _echo = echoToConsole;
    }

    public void Write(string message)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}  {message}";

        lock (_gate)
        {
            if (_disposed)
            {
                return;
            }

            try
            {
                EnsureWriter();
                _writer!.WriteLine(line);
                _writer.Flush();
            }
            catch (Exception)
            {
                // 日志失败不能拖垮抽屉。
            }
        }

        if (_echo)
        {
            Console.WriteLine(line);
        }
    }

    private void EnsureWriter()
    {
        if (_writer is not null)
        {
            return;
        }

        var directory = Path.GetDirectoryName(_path);
        if (!string.IsNullOrEmpty(directory) && !Directory.Exists(directory))
        {
            Directory.CreateDirectory(directory);
        }

        RollIfNeeded();

        _writer = new StreamWriter(
            new FileStream(_path, FileMode.Append, FileAccess.Write, FileShare.Read),
            new UTF8Encoding(false))
        {
            AutoFlush = true,
        };
    }

    private void RollIfNeeded()
    {
        try
        {
            var info = new FileInfo(_path);
            if (!info.Exists || info.Length < MaxBytes)
            {
                return;
            }

            var backup = Path.ChangeExtension(_path, ".1.log");
            if (File.Exists(backup))
            {
                File.Delete(backup);
            }

            File.Move(_path, backup);
        }
        catch (Exception)
        {
            // 滚动失败就继续往原文件追加。
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _writer?.Dispose();
            _writer = null;
        }
    }
}
