using System.Windows;

namespace CursorDelegate.Progress;

/// <summary>進捗ビューアのアプリケーション入口です。</summary>
public partial class App : System.Windows.Application
{
    /// <summary>コマンドラインで指定されたNamed Pipeへ接続してメイン画面を表示します。</summary>
    protected override void OnStartup(StartupEventArgs eventArgs)
    {
        base.OnStartup(eventArgs);
        try
        {
            var options = ProgressViewerOptions.Parse(eventArgs.Args);
            var window = new MainWindow(options);
            MainWindow = window;
            window.Show();
        }
        catch (Exception exception)
        {
            System.Windows.MessageBox.Show(exception.Message, "Cursor Progress", MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown(1);
        }
    }
}
