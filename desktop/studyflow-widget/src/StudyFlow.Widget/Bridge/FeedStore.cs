using System.IO;
using System.Windows.Threading;
using StudyFlow.Widget.Models;

namespace StudyFlow.Widget.Bridge;

/// <summary>
/// 读取并监听 <c>feed.json</c>。
///
/// <para>纪律：**解析失败不清空界面**。保留最后一次成功的快照，把失败原因挂在
/// <see cref="LastError"/> 上，由界面显示"数据截至 HH:mm"——抽屉比主程序活得久，
/// 不能因为一次半截写入就变成空白或崩溃。</para>
/// </summary>
public sealed class FeedStore : IDisposable
{
    private readonly DispatcherTimer _debounce;
    private FileSystemWatcher? _watcher;
    private bool _disposed;

    public FeedStore(TimeSpan? debounce = null)
    {
        _debounce = new DispatcherTimer(DispatcherPriority.Background)
        {
            Interval = debounce ?? TimeSpan.FromMilliseconds(250),
        };
        _debounce.Tick += (_, _) =>
        {
            _debounce.Stop();
            Reload();
        };
    }

    /// <summary>最近一次成功解析的快照；从未成功过则为 null。</summary>
    public FeedDocument? Current { get; private set; }

    /// <summary>最近一次读取失败的原因；成功时为 null。</summary>
    public string? LastError { get; private set; }

    /// <summary>快照或错误状态发生变化。在 UI 线程上触发。</summary>
    public event EventHandler? Changed;

    /// <summary>首次加载 + 启动监听。目录不存在时不会抛异常。</summary>
    public void Start()
    {
        Reload();

        try
        {
            var directory = WidgetPaths.Root;
            if (!Directory.Exists(directory))
            {
                Directory.CreateDirectory(directory);
            }

            _watcher = new FileSystemWatcher(directory)
            {
                Filter = "feed.json",
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.FileName,
                EnableRaisingEvents = true,
            };

            _watcher.Changed += OnFileTouched;
            _watcher.Created += OnFileTouched;
            _watcher.Renamed += OnFileTouched;
        }
        catch (Exception ex)
        {
            LastError = $"无法监听 feed.json：{ex.Message}";
        }
    }

    private void OnFileTouched(object sender, FileSystemEventArgs e)
    {
        // 主程序"写 tmp 再 rename"会连发多个事件；合并成一次读取。
        _debounce.Stop();
        _debounce.Start();
    }

    /// <summary>立即重读一次（也供"手动刷新"与自检使用）。</summary>
    public void Reload()
    {
        if (_disposed)
        {
            return;
        }

        var path = WidgetPaths.Feed;
        FeedDocument document;

        if (!File.Exists(path))
        {
            document = FeedDocument.Fail(FeedLoadStatus.Missing, "找不到 feed.json（主程序从未发布过快照？）");
        }
        else
        {
            try
            {
                // 主程序可能正在 rename，用 FileShare.ReadWrite|Delete 打开并重试一次。
                var text = ReadWithRetry(path);
                document = FeedDocument.Parse(text, DateTimeOffset.Now);
            }
            catch (Exception ex)
            {
                document = FeedDocument.Fail(FeedLoadStatus.Unreadable, $"读取失败：{ex.Message}");
            }
        }

        if (document.IsUsable)
        {
            Current = document;
            LastError = null;
        }
        else
        {
            LastError = document.Error;
            if (Current is null)
            {
                // 从未成功过：也要让界面知道"没有可用数据"。
                Current = document;
            }
        }

        Changed?.Invoke(this, EventArgs.Empty);
    }

    private static string ReadWithRetry(string path)
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                using var stream = new FileStream(
                    path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var reader = new StreamReader(stream, System.Text.Encoding.UTF8);
                return reader.ReadToEnd();
            }
            catch (IOException) when (attempt < 2)
            {
                Thread.Sleep(40);
            }
        }
    }

    public void Dispose()
    {
        _disposed = true;
        _debounce.Stop();

        if (_watcher is not null)
        {
            _watcher.EnableRaisingEvents = false;
            _watcher.Changed -= OnFileTouched;
            _watcher.Created -= OnFileTouched;
            _watcher.Renamed -= OnFileTouched;
            _watcher.Dispose();
            _watcher = null;
        }
    }
}
