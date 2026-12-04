using System.IO;
using System.Windows.Threading;
using StudyFlow.Widget.Bridge;

namespace StudyFlow.Widget.Bridge;

/// <summary>
/// 监听 <c>endpoint.json</c> 的出现与消失，用来切换"已连接 / 离线"。
/// 用文件监听而不是定时探测：主程序不在时不该有任何周期性开销。
/// </summary>
public sealed class EndpointWatcher : IDisposable
{
    private readonly DispatcherTimer _debounce;
    private FileSystemWatcher? _watcher;

    public EndpointWatcher()
    {
        _debounce = new DispatcherTimer(DispatcherPriority.Background)
        {
            Interval = TimeSpan.FromMilliseconds(150),
        };
        _debounce.Tick += (_, _) =>
        {
            _debounce.Stop();
            Changed?.Invoke(this, EventArgs.Empty);
        };
    }

    public event EventHandler? Changed;

    public void Start()
    {
        try
        {
            var directory = WidgetPaths.Root;
            if (!Directory.Exists(directory))
            {
                Directory.CreateDirectory(directory);
            }

            _watcher = new FileSystemWatcher(directory)
            {
                Filter = "endpoint.json",
                NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite,
                EnableRaisingEvents = true,
            };

            _watcher.Created += Bump;
            _watcher.Deleted += Bump;
            _watcher.Changed += Bump;
        }
        catch (Exception)
        {
            // 监听失败就退化成"只在刷新时读一次"，不影响功能。
        }
    }

    private void Bump(object sender, FileSystemEventArgs e)
    {
        _debounce.Stop();
        _debounce.Start();
    }

    public void Dispose()
    {
        _debounce.Stop();
        if (_watcher is not null)
        {
            _watcher.EnableRaisingEvents = false;
            _watcher.Created -= Bump;
            _watcher.Deleted -= Bump;
            _watcher.Changed -= Bump;
            _watcher.Dispose();
            _watcher = null;
        }
    }
}
