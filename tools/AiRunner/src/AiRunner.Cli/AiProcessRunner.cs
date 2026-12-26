using System.Diagnostics;
using System.Text;
using AiRunner.Shared;

namespace AiRunner.Cli;

/// <summary>解決済みCLI起動コマンドです。</summary>
public sealed record ResolvedInvocation(string FileName, IReadOnlyList<string> PrefixArguments, string DisplayName);

/// <summary>共通プロセス実行の要求設定です。</summary>
public sealed record AiProcessRequest(
    ResolvedInvocation Invocation,
    IReadOnlyList<string> Arguments,
    string WorkingDirectory,
    string? StdinText,
    int IdleTimeoutSeconds,
    int MaxTotalSeconds,
    bool StripGitEnvironment,
    Func<string, Task> OnStdoutLine,
    Func<string, Task> OnStderrLine,
    Action<TimeSpan, TimeSpan>? OnHeartbeat = null);

/// <summary>共通プロセス実行の結果です。</summary>
public sealed record AiProcessResult(
    int ExitCode,
    string Stdout,
    string Stderr,
    string? StdinWriteError,
    bool Cancelled,
    ReviewTimeoutDecision? TimeoutDecision,
    TimeSpan Elapsed);

/// <summary>AI CLIプロセスの起動、非同期stdin/stdout/stderrポンプ、タイムアウト監視、キャンセルを共通化します。</summary>
public static class AiProcessRunner
{
    /// <summary>進捗ビューア実行ファイルのパスを解決します（明示指定→同階層→リポジトリ内ビルド成果物の順）。</summary>
    public static string ResolveProgressViewerExecutable(string? overridePath, string? baseDirectory = null)
    {
        if (!string.IsNullOrWhiteSpace(overridePath))
        {
            return Path.GetFullPath(overridePath);
        }

        var baseDir = string.IsNullOrWhiteSpace(baseDirectory) ? AppContext.BaseDirectory : baseDirectory;
        var adjacent = Path.Combine(baseDir, "AiRunner.Progress.exe");
        if (File.Exists(adjacent))
        {
            return adjacent;
        }

        var normalized = baseDir.Replace('/', Path.DirectorySeparatorChar);
        var configs = normalized.Contains($"{Path.DirectorySeparatorChar}Release{Path.DirectorySeparatorChar}", StringComparison.OrdinalIgnoreCase)
            || normalized.EndsWith($"{Path.DirectorySeparatorChar}Release", StringComparison.OrdinalIgnoreCase)
            ? new[] { "Release", "Debug" }
            : new[] { "Debug", "Release" };

        var current = new DirectoryInfo(baseDir);
        for (var depth = 0; depth < 5 && current is not null; depth++, current = current.Parent)
        {
            foreach (var config in configs)
            {
                var candidate = Path.Combine(current.FullName, "AiRunner.Progress", "bin", config, "net10.0-windows", "AiRunner.Progress.exe");
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }
        }

        return adjacent;
    }

    /// <summary>コマンド名またはファイルパスをプラットフォーム実行形式へ解決します。</summary>
    public static ResolvedInvocation ResolveInvocation(string command, string displayLabel = "CLI")
    {
        var resolved = File.Exists(command) ? Path.GetFullPath(command) : FindOnPath(command);
        if (resolved is null)
        {
            throw new FileNotFoundException($"{displayLabel} command '{command}' が見つかりません。");
        }

        var extension = Path.GetExtension(resolved);
        if (extension.Equals(".ps1", StringComparison.OrdinalIgnoreCase))
        {
            var pwsh = FindPwshExecutable();
            return new ResolvedInvocation(pwsh, ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", resolved], resolved);
        }

        if (extension.Equals(".cmd", StringComparison.OrdinalIgnoreCase)
            || extension.Equals(".bat", StringComparison.OrdinalIgnoreCase))
        {
            return new ResolvedInvocation("cmd.exe", ["/d", "/c", resolved], resolved);
        }

        return new ResolvedInvocation(resolved, [], resolved);
    }

    /// <summary>プロセスを非同期で実行し、全出力とstdin書き込みエラーを取りこぼしなく回収します。</summary>
    public static async Task<AiProcessResult> RunAsync(AiProcessRequest request, CancellationToken cancellationToken)
    {
        var startInfo = new ProcessStartInfo(request.Invocation.FileName)
        {
            WorkingDirectory = request.WorkingDirectory,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        foreach (var prefix in request.Invocation.PrefixArguments)
        {
            startInfo.ArgumentList.Add(prefix);
        }
        foreach (var argument in request.Arguments)
        {
            startInfo.ArgumentList.Add(argument);
        }
        if (request.StripGitEnvironment)
        {
            foreach (var key in startInfo.Environment.Keys.Where(k => k.StartsWith("GIT_", StringComparison.OrdinalIgnoreCase)).ToList())
            {
                startInfo.Environment.Remove(key);
            }
        }

        using var process = Process.Start(startInfo)
            ?? throw new InvalidOperationException($"{request.Invocation.DisplayName} を開始できませんでした。");

        var stopwatch = Stopwatch.StartNew();
        var tracker = new ReviewTimeoutTracker(request.IdleTimeoutSeconds, request.MaxTotalSeconds, DateTimeOffset.UtcNow);
        var stdoutBuilder = new StringBuilder();
        var stderrBuilder = new StringBuilder();
        string? stdinWriteError = null;
        string? stdinFatalError = null;

        var stdoutTask = PumpLinesAsync(process.StandardOutput, async line =>
        {
            tracker.ObserveActivity(DateTimeOffset.UtcNow);
            stdoutBuilder.Append(line).Append('\n');
            await request.OnStdoutLine(line).ConfigureAwait(false);
        });

        var stderrTask = PumpLinesAsync(process.StandardError, async line =>
        {
            tracker.ObserveActivity(DateTimeOffset.UtcNow);
            stderrBuilder.Append(line).Append('\n');
            await request.OnStderrLine(line).ConfigureAwait(false);
        });

        var stdinTask = Task.Run(async () =>
        {
            try
            {
                if (!string.IsNullOrEmpty(request.StdinText))
                {
                    await process.StandardInput.WriteAsync(request.StdinText.AsMemory()).ConfigureAwait(false);
                    await process.StandardInput.FlushAsync().ConfigureAwait(false);
                }
            }
            catch (IOException ex)
            {
                // CLIが認証エラーやモデル非対応等でstdinを読まずに早期終了した場合に備え、まず出力と終了コードを回収する。
                stdinWriteError ??= ex.Message;
            }
            catch (Exception ex)
            {
                stdinFatalError ??= ex.Message;
            }
            finally
            {
                try
                {
                    process.StandardInput.Close();
                }
                catch (IOException ex)
                {
                    // StreamWriterバッファのフラッシュがClose時にパイプ切断された場合も記録する。
                    stdinWriteError ??= ex.Message;
                }
                catch (ObjectDisposedException)
                {
                }
            }
        });

        using var monitorCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var monitorTask = MonitorAsync(process, tracker, request.OnHeartbeat, monitorCancellation.Token);

        try
        {
            var exitTask = process.WaitForExitAsync(cancellationToken);
            var winner = await Task.WhenAny(exitTask, monitorTask).ConfigureAwait(false);
            if (winner == monitorTask)
            {
                var decision = await monitorTask.ConfigureAwait(false);
                TryKillProcessTree(process);
                await WaitForExitSafeAsync(process, TimeSpan.FromSeconds(3)).ConfigureAwait(false);
                await DrainTasksAsync(stdoutTask, stderrTask, stdinTask, TimeSpan.FromSeconds(3)).ConfigureAwait(false);
                return new AiProcessResult(
                    124,
                    stdoutBuilder.ToString(),
                    stderrBuilder.ToString(),
                    stdinWriteError,
                    Cancelled: false,
                    TimeoutDecision: decision,
                    Elapsed: stopwatch.Elapsed);
            }

            await exitTask.ConfigureAwait(false);
            monitorCancellation.Cancel();
            try { await monitorTask.ConfigureAwait(false); }
            catch (OperationCanceledException) { }

            await Task.WhenAll(stdoutTask, stderrTask, stdinTask).ConfigureAwait(false);
            if (stdinFatalError is not null)
            {
                throw new InvalidOperationException($"プロセスへの入力に失敗しました: {stdinFatalError}");
            }

            return new AiProcessResult(
                process.ExitCode,
                stdoutBuilder.ToString(),
                stderrBuilder.ToString(),
                stdinWriteError,
                Cancelled: false,
                TimeoutDecision: null,
                Elapsed: stopwatch.Elapsed);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            TryKillProcessTree(process);
            await WaitForExitSafeAsync(process, TimeSpan.FromSeconds(3)).ConfigureAwait(false);
            await DrainTasksAsync(stdoutTask, stderrTask, stdinTask, TimeSpan.FromSeconds(3)).ConfigureAwait(false);
            return new AiProcessResult(
                3,
                stdoutBuilder.ToString(),
                stderrBuilder.ToString(),
                stdinWriteError,
                Cancelled: true,
                TimeoutDecision: null,
                Elapsed: stopwatch.Elapsed);
        }
        finally
        {
            monitorCancellation.Cancel();
            try { await monitorTask.ConfigureAwait(false); }
            catch (OperationCanceledException) { }
            TryKillProcessTree(process);
        }
    }

    private static async Task<ReviewTimeoutDecision> MonitorAsync(
        Process process,
        ReviewTimeoutTracker tracker,
        Action<TimeSpan, TimeSpan>? onHeartbeat,
        CancellationToken cancellationToken)
    {
        var lastHeartbeat = Stopwatch.StartNew();
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(250));
        while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
        {
            var decision = tracker.Evaluate(DateTimeOffset.UtcNow);
            if (decision.IsTimedOut && !process.HasExited)
            {
                return decision;
            }

            if (onHeartbeat is not null && lastHeartbeat.Elapsed >= TimeSpan.FromSeconds(30))
            {
                onHeartbeat(decision.Elapsed, decision.IdleElapsed);
                lastHeartbeat.Restart();
            }
        }

        throw new OperationCanceledException(cancellationToken);
    }

    private static async Task PumpLinesAsync(StreamReader reader, Func<string, Task> handleLine)
    {
        string? line;
        while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) is not null)
        {
            await handleLine(line).ConfigureAwait(false);
        }
    }

    private static async Task WaitForExitSafeAsync(Process process, TimeSpan timeout)
    {
        if (process.HasExited) { return; }
        try
        {
            using var cts = new CancellationTokenSource(timeout);
            await process.WaitForExitAsync(cts.Token).ConfigureAwait(false);
        }
        catch
        {
        }
    }

    private static async Task DrainTasksAsync(Task stdoutTask, Task stderrTask, Task stdinTask, TimeSpan timeout)
    {
        try
        {
            await Task.WhenAll(stdoutTask, stderrTask, stdinTask).WaitAsync(timeout).ConfigureAwait(false);
        }
        catch
        {
        }
    }

    private static void TryKillProcessTree(Process process)
    {
        try
        {
            if (!process.HasExited)
            {
                process.Kill(entireProcessTree: true);
            }
        }
        catch
        {
        }
    }

    private static string FindPwshExecutable()
    {
        var current = Path.Combine(AppContext.BaseDirectory, "pwsh.exe");
        if (File.Exists(current)) { return current; }
        return FindOnPath("pwsh") ?? "pwsh";
    }

    private static string? FindOnPath(string command)
    {
        var extensions = Path.HasExtension(command)
            ? new[] { string.Empty }
            : new[] { ".exe", ".ps1", ".cmd", ".bat", string.Empty };
        foreach (var directory in (Environment.GetEnvironmentVariable("PATH") ?? string.Empty)
            .Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (var extension in extensions)
            {
                var candidate = Path.Combine(directory.Trim('"'), command + extension);
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }
        }

        return null;
    }
}
