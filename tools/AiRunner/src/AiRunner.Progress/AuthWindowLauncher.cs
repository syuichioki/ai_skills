using System.Diagnostics;
using System.IO;
using AiRunner.Shared;

namespace AiRunner.Progress;

/// <summary>認証が必要なCLI向けにコンソールウィンドウ（login）を安全に起動します。</summary>
public static class AuthWindowLauncher
{
    /// <summary>検証済みAuthPromptInfoから認証用コンソールウィンドウの起動設定を生成します。</summary>
    public static ProcessStartInfo CreateLoginStartInfo(AuthPromptInfo authPrompt)
    {
        if (!AuthRequirementDetector.IsAllowedCliExecutable(authPrompt.Reviewer, authPrompt.ExecutablePath))
        {
            throw new InvalidOperationException(
                $"許可されていない認証コマンドです: reviewer={authPrompt.Reviewer}, executable={authPrompt.ExecutablePath}");
        }

        var fullPath = Path.GetFullPath(authPrompt.ExecutablePath);
        var extension = Path.GetExtension(fullPath);
        var loginArguments = AuthRequirementDetector.GetLoginArguments(authPrompt.Reviewer);

        if (extension.Equals(".ps1", StringComparison.OrdinalIgnoreCase))
        {
            return new ProcessStartInfo(FindPowerShellExecutable())
            {
                Arguments = $"-NoProfile -ExecutionPolicy Bypass -File \"{fullPath}\" {loginArguments}",
                WorkingDirectory = Path.GetTempPath(),
                UseShellExecute = true,
                WindowStyle = ProcessWindowStyle.Normal
            };
        }

        if (extension.Equals(".cmd", StringComparison.OrdinalIgnoreCase)
            || extension.Equals(".bat", StringComparison.OrdinalIgnoreCase))
        {
            return new ProcessStartInfo("cmd.exe")
            {
                Arguments = $"/c \"\"{fullPath}\" {loginArguments}\"",
                WorkingDirectory = Path.GetTempPath(),
                UseShellExecute = true,
                WindowStyle = ProcessWindowStyle.Normal
            };
        }

        return new ProcessStartInfo(fullPath)
        {
            Arguments = loginArguments,
            WorkingDirectory = Path.GetTempPath(),
            UseShellExecute = true,
            WindowStyle = ProcessWindowStyle.Normal
        };
    }

    /// <summary>認証用コンソールウィンドウを起動し、作成したプロセスを返します。</summary>
    public static Process? Launch(AuthPromptInfo authPrompt)
    {
        var startInfo = CreateLoginStartInfo(authPrompt);
        var fullPath = Path.GetFullPath(authPrompt.ExecutablePath);
        if (!File.Exists(fullPath))
        {
            throw new FileNotFoundException("認証用CLIが見つかりません。", fullPath);
        }

        return Process.Start(startInfo);
    }

    private static string FindPowerShellExecutable()
    {
        foreach (var directory in (Environment.GetEnvironmentVariable("PATH") ?? string.Empty)
            .Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var candidate = Path.Combine(directory.Trim('"'), "pwsh.exe");
            if (File.Exists(candidate))
            {
                return candidate;
            }
        }

        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
    }
}
