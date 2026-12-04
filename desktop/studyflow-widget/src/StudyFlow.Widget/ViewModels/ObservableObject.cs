using System.ComponentModel;
using System.Runtime.CompilerServices;

namespace StudyFlow.Widget.ViewModels;

/// <summary>极小实现的变更通知基类。刻意不引入 MVVM 框架：抽屉只有二十几个属性。</summary>
public abstract class ObservableObject : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Raise([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    protected bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return false;
        }

        field = value;
        Raise(name);
        return true;
    }
}
