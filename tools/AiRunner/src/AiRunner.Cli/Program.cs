using System.Diagnostics;
using System.Text;
using System.Text.Json;
using AiRunner.Shared;

namespace AiRunner.Cli;

/// <summary>Cursor CLIを実行し、端末とWPFビューアへ同じ事実ベース進捗を配信します。</summary>
public static class Program
{
    private const int ProgressViewerFailureExitCode = 70;
    private const int TrayCancellationExitCode = 3;
    private const int DelegationTimeoutExitCode = 124;

    /// <summary>CLIエントリポイントです。</summary>
    public static async Task<int> Main(string[] args)
    {
        try
        {
            if (args.Length > 0 && string.Equals(args[0], "review", StringComparison.OrdinalIgnoreCase))
            {
                return await ReviewRunner.RunAsync(args[1..]).ConfigureAwait(false);
            }

            var delegateArgs = args.Length > 0 && string.Equals(args[0], "delegate", StringComparison.OrdinalIgnoreCase)
                ? args[1..]
                : args;
            var parsed = CommandLineParser.Parse(delegateArgs);
            if (parsed.ListModels)
            {
                return await RunListModelsAsync(parsed.CursorCommand).ConfigureAwait(false);
            }
            return await RunDelegationAsync(parsed.Options!).ConfigureAwait(false);
        }
        catch (Exception exception)
        {
            Console.Error.WriteLine(exception.Message);
            return 1;
        }
    }

    private static async Task<int> RunDelegationAsync(DelegateOptions options)
    {
        var workspace = Path.GetFullPath(options.Workspace);
        var briefPath = Path.GetFullPath(options.BriefPath);
        if (!Directory.Exists(workspace))
        {
            throw new DirectoryNotFoundException($"Workspace '{workspace}' はディレクトリではありません。");
        }
        if (!File.Exists(briefPath))
        {
            throw new FileNotFoundException("Implementation Briefが見つかりません。", briefPath);
        }

        var artifactRoot = Path.GetFullPath(options.ArtifactRoot);
        Directory.CreateDirectory(artifactRoot);
        ArtifactRetentionManager.Maintain(artifactRoot, Console.WriteLine);
        var artifactPath = Path.Combine(artifactRoot, options.TaskId);
        if (Directory.Exists(artifactPath))
        {
            throw new InvalidOperationException($"成果物ディレクトリは既に存在します: {artifactPath}");
        }
        Directory.CreateDirectory(artifactPath);
        File.Copy(briefPath, Path.Combine(artifactPath, "implementation-brief.md"));

        DelegationRepositorySession? repositorySession = null;
        DelegationRepositoryState? repositoryState = null;
        var executionWorkspace = workspace;
        var beforeStatus = default(string);
        DelegationTimeoutDecision? timeoutDecision = null;
        DateTimeOffset? lastProgressAt = null;
        string? lastProgressEvent = null;
        var state = new CursorRunState();
        var sequence = 0L;
        var toolCalls = 0;
        var terminalSent = false;
        ProgressKind? terminalKind = null;
        await using var publisher = new ProgressPipePublisher($"AiRunner.{options.TaskId}.{Guid.NewGuid():N}");
        var controlPipeName = $"AiRunner.Control.{options.TaskId}.{Guid.NewGuid():N}";
        await using var controlListener = new ControlPipeListener(controlPipeName);
        var viewer = StartProgressViewer(options, publisher.PipeName, controlPipeName, artifactPath);

        void Emit(ProgressKind kind, string phase, string summary, string? detail, bool isTerminal)
        {
            if (kind is ProgressKind.Search or ProgressKind.Read or ProgressKind.Edit or ProgressKind.Write or ProgressKind.Execute or ProgressKind.Test or ProgressKind.Tool)
            {
                toolCalls++;
            }
            var progressEvent = new ProgressEvent(1, Interlocked.Increment(ref sequence), DateTimeOffset.UtcNow, kind, phase, summary, detail, isTerminal);
            publisher.Publish(progressEvent);
            lastProgressAt = progressEvent.TimestampUtc;
            lastProgressEvent = $"{phase}: {summary}";
            terminalSent |= isTerminal;
            if (isTerminal)
            {
                terminalKind = kind;
                publisher.PublishAssistantText(new AssistantTextUpdate(string.Empty, true));
            }
            Console.WriteLine(ToConsoleLine(progressEvent));
        }

        var startedAt = DateTimeOffset.UtcNow;
        var cursorExitCode = 1;
        var cancelledFromTray = false;
        Exception? delegationException = null;
        try
        {
            var requestedIsolationMode = options.UseWorktree ? "GitWorktree" : options.IsolationMode;
            repositorySession = await DelegationRepositorySession.PrepareAsync(workspace, artifactPath, requestedIsolationMode).ConfigureAwait(false);
            repositoryState = repositorySession.State;
            await repositorySession.WriteStateAsync(artifactPath).ConfigureAwait(false);
            executionWorkspace = repositorySession.EffectiveWorkspace;
            beforeStatus = await SaveGitSnapshotAsync(executionWorkspace, artifactPath, "before").ConfigureAwait(false);

            Emit(ProgressKind.Start, "開始", "成果物を作成しました", artifactPath, false);
            if (!viewer.Started)
            {
                Emit(ProgressKind.Warning, "進捗表示", "WPF進捗ビューアを起動できませんでした", viewer.Error, false);
            }

            var invocation = ResolveCursorInvocation(options.CursorCommand);
            var prompt = CreateDelegationPrompt(Path.Combine(artifactPath, "implementation-brief.md"), options.AdditionalInstructions);
            var cursorArguments = CreateCursorArguments(options, executionWorkspace, prompt);
            var commandLine = string.Join(' ', new[] { invocation.DisplayName }.Concat(cursorArguments.Take(cursorArguments.Count - 1)).Append("[delegation prompt]"));
            await File.WriteAllTextAsync(Path.Combine(artifactPath, "cursor-command.txt"), commandLine, new UTF8Encoding(false)).ConfigureAwait(false);

            Emit(ProgressKind.Start, "開始", "Cursor実装委譲を開始しました", options.Model, false);
            var cursorRun = await RunCursorAsync(invocation, cursorArguments, artifactPath, state, options.VerboseEvents, Emit, options.IdleTimeoutSeconds, controlListener.ExitToken, publisher).ConfigureAwait(false);
            cursorExitCode = cursorRun.ExitCode;
            timeoutDecision = cursorRun.TimeoutDecision;
            cancelledFromTray = controlListener.ExitRequested;

            if (!cancelledFromTray && timeoutDecision is null && cursorExitCode != 0 && viewer.Started && viewer.Process is { HasExited: false } && !options.ProgressTestMode)
            {
                var stderrLogPath = Path.Combine(artifactPath, "cursor-stderr.log");
                var stderrText = File.Exists(stderrLogPath) ? await File.ReadAllTextAsync(stderrLogPath, Encoding.UTF8).ConfigureAwait(false) : string.Empty;
                // assistant 本文を含む cursor-raw.jsonl 全体は誤検知の原因になるため、stderr とツール未実行時の result エラーのみ判定する。
                if (AuthRequirementDetector.IsAuthenticationRequired(toolCalls == 0 ? state.FinalResult : null, stderrText))
                {
                    var displayCommand = AuthRequirementDetector.BuildDisplayCommand("Cursor", invocation.DisplayName);
                    Emit(ProgressKind.Warning, "認証待ち", "Cursor CLI の認証を待っています", displayCommand, false);
                    publisher.PublishAuthPrompt(new AuthPromptInfo("Cursor", invocation.DisplayName, displayCommand));
                    var authCompleted = await controlListener.WaitForAuthCompletedAsync(TimeSpan.FromMinutes(5), controlListener.ExitToken).ConfigureAwait(false);
                    cancelledFromTray = controlListener.ExitRequested;
                    if (authCompleted && !cancelledFromTray)
                    {
                        publisher.ClearAuthPrompt();
                        Emit(ProgressKind.Start, "再開", "認証が完了しました。実装委譲を再開します", options.Model, false);
                        state = new CursorRunState();
                        toolCalls = 0;
                        terminalSent = false;
                        cursorRun = await RunCursorAsync(invocation, cursorArguments, artifactPath, state, options.VerboseEvents, Emit, options.IdleTimeoutSeconds, controlListener.ExitToken, publisher).ConfigureAwait(false);
                        cursorExitCode = cursorRun.ExitCode;
                        timeoutDecision = cursorRun.TimeoutDecision;
                        cancelledFromTray = controlListener.ExitRequested;
                    }
                    else if (!cancelledFromTray)
                    {
                        Emit(ProgressKind.Failed, "認証タイムアウト", "Cursor CLI の認証がタイムアウトしました", displayCommand, true);
                    }
                }
            }
            if (cancelledFromTray)
            {
                cursorExitCode = TrayCancellationExitCode;
                if (!terminalSent)
                {
                    Emit(ProgressKind.Cancelled, "キャンセル", "トレイメニューから実行がキャンセルされました", null, true);
                }

                Console.WriteLine("トレイメニューから実行がキャンセルされました。");
            }
            else if (!terminalSent)
            {
                var authRequired = false;
                if (cursorExitCode != 0)
                {
                    var stderrLogPath = Path.Combine(artifactPath, "cursor-stderr.log");
                    var stderrText = File.Exists(stderrLogPath) ? await File.ReadAllTextAsync(stderrLogPath, Encoding.UTF8).ConfigureAwait(false) : string.Empty;
                    authRequired = AuthRequirementDetector.IsAuthenticationRequired(toolCalls == 0 ? state.FinalResult : null, stderrText);
                }
                if (authRequired)
                {
                    var displayCommand = AuthRequirementDetector.BuildDisplayCommand("Cursor", invocation.DisplayName);
                    publisher.PublishAuthPrompt(new AuthPromptInfo("Cursor", invocation.DisplayName, displayCommand));
                    Emit(ProgressKind.Failed, "認証必要", "Cursor CLI の認証が必要です", displayCommand, true);
                }
                else
                {
                    var kind = cursorExitCode == 0 ? ProgressKind.Completed : ProgressKind.Failed;
                    Emit(kind, kind == ProgressKind.Completed ? "完了" : "失敗", cursorExitCode == 0 ? "Cursorプロセスが正常終了しました" : "Cursorプロセスが失敗しました", $"終了コード: {cursorExitCode}", true);
                }
            }
        }
        catch (Exception exception)
        {
            delegationException = exception;
            cursorExitCode = 1;
            if (!terminalSent)
            {
                Emit(ProgressKind.Failed, "失敗", "Cursor委譲を開始または実行できませんでした", exception.Message, true);
            }
            await File.WriteAllTextAsync(Path.Combine(artifactPath, "delegate-error.txt"), exception.ToString(), new UTF8Encoding(false)).ConfigureAwait(false);
            Console.Error.WriteLine(exception.Message);
        }

        var endedAt = DateTimeOffset.UtcNow;
        var afterStatus = await SaveGitSnapshotAsync(executionWorkspace, artifactPath, "after").ConfigureAwait(false);
        await WriteCursorResultAsync(artifactPath, executionWorkspace, options, startedAt, endedAt, cursorExitCode, state, beforeStatus, afterStatus, cancelledFromTray, repositoryState, timeoutDecision, lastProgressAt, lastProgressEvent).ConfigureAwait(false);

        var viewerResult = await ConfirmProgressViewerAsync(options.ProgressTestMode, viewer).ConfigureAwait(false);
        if (viewer.Started && viewer.Process is { HasExited: false })
        {
            await publisher.WaitForDeliveryAsync(TimeSpan.FromSeconds(3)).ConfigureAwait(false);
        }
        var finalExitCode = cancelledFromTray
            ? TrayCancellationExitCode
            : cursorExitCode != 0
                ? cursorExitCode
                : options.ProgressTestMode && (!viewer.Started || !viewerResult.Closed || viewerResult.TimedOut)
                    ? ProgressViewerFailureExitCode
                    : delegationException is null ? 0 : 1;
        if (options.ProgressTestMode)
        {
            await WriteProgressTestResultAsync(artifactPath, cursorExitCode, finalExitCode, viewer, viewerResult, terminalSent, terminalKind).ConfigureAwait(false);
        }

        Console.WriteLine($"[Cursor][ARTIFACTS] {artifactPath}");
        return finalExitCode;
    }

    private static async Task<int> RunListModelsAsync(string cursorCommand)
    {
        var invocation = ResolveCursorInvocation(cursorCommand);
        return await RunPassthroughAsync(invocation, ["--list-models"]).ConfigureAwait(false);
    }

    private static IReadOnlyList<string> CreateCursorArguments(DelegateOptions options, string workspace, string prompt)
    {
        var arguments = new List<string> { "--workspace", workspace, "--trust", "--print", "--output-format", "stream-json", "--stream-partial-output" };
        if (options.Mode != "default") { arguments.AddRange(["--mode", options.Mode]); }
        if (!string.IsNullOrWhiteSpace(options.Model)) { arguments.AddRange(["--model", options.Model]); }
        if (options.Force) { arguments.Add("--force"); }
        if (options.SandboxEnabled) { arguments.AddRange(["--sandbox", "enabled"]); }
        else if (options.DisableSandbox) { arguments.AddRange(["--sandbox", "disabled"]); }
        arguments.Add(prompt);
        return arguments;
    }

    private static string CreateDelegationPrompt(string artifactBriefPath, string? additionalInstructions)
    {
        var prompt = $"""
[CODEX_DELEGATED_TASK]

You are the implementation worker. Read and follow the approved Cursor Implementation Brief at:
{artifactBriefPath}

The brief is supplied as approved read-only context. Work only in the supplied workspace. Implement the brief, run its verification commands, and make only straightforward fixes for failures caused by your changes. Do not alter the brief, redefine requirements, make unplanned architectural decisions, commit, push, or modify files outside the workspace.

At the end, report in Japanese using these headings: Changed Files, Commands and Results, Deviations from Brief, Issues / Uncertainties.
""";
        return string.IsNullOrWhiteSpace(additionalInstructions) ? prompt : $"{prompt}\nAdditional approved instructions:\n{additionalInstructions}";
    }

    private static async Task<CursorExecutionResult> RunCursorAsync(
        ProcessInvocation invocation,
        IReadOnlyList<string> cursorArguments,
        string artifactPath,
        CursorRunState state,
        bool verboseEvents,
        Action<ProgressKind, string, string, string?, bool> emit,
        int idleTimeoutSeconds,
        CancellationToken cancellationToken,
        ProgressPipePublisher publisher)
    {
        var startInfo = CreateStartInfo(invocation, cursorArguments);
        using var process = new Process { StartInfo = startInfo };
        if (!process.Start()) { throw new InvalidOperationException("Cursorプロセスを開始できませんでした。"); }

        using var killRegistration = cancellationToken.Register(() =>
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
                // 終了競合は無視します。
            }
        });

        var timeoutTracker = new DelegationProgressTracker(idleTimeoutSeconds);
        await using var rawWriter = new StreamWriter(Path.Combine(artifactPath, "cursor-raw.jsonl"), false, new UTF8Encoding(false));
        await using var stderrWriter = new StreamWriter(Path.Combine(artifactPath, "cursor-stderr.log"), false, new UTF8Encoding(false));
        var stdoutTask = PumpLinesAsync(process.StandardOutput, async line =>
        {
            if (!string.IsNullOrWhiteSpace(line)) { timeoutTracker.ObserveOutput(DateTimeOffset.UtcNow); }
            await rawWriter.WriteLineAsync(line).ConfigureAwait(false);
            await rawWriter.FlushAsync().ConfigureAwait(false);
            var assistantChunk = CursorEventFormatter.TryExtractAssistantTextChunk(line);
            if (assistantChunk is not null)
            {
                publisher.PublishAssistantText(new AssistantTextUpdate(assistantChunk, false));
            }
            foreach (var item in CursorEventFormatter.ParseStdout(line, state, verboseEvents))
            {
                emit(item.Kind, item.Phase, item.Summary, item.Detail, item.IsTerminal);
            }
        });
        var stderrTask = PumpLinesAsync(process.StandardError, async line =>
        {
            if (!string.IsNullOrWhiteSpace(line)) { timeoutTracker.ObserveOutput(DateTimeOffset.UtcNow); }
            await stderrWriter.WriteLineAsync(line).ConfigureAwait(false);
            await stderrWriter.FlushAsync().ConfigureAwait(false);
            var item = CursorEventFormatter.ParseStderr(line);
            emit(item.Kind, item.Phase, item.Summary, item.Detail, item.IsTerminal);
        });

        using var timeoutCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var timeoutTask = MonitorTimeoutAsync(process, timeoutTracker, emit, timeoutCancellation.Token);
        try
        {
            var processTask = process.WaitForExitAsync(cancellationToken);
            var completed = await Task.WhenAny(processTask, timeoutTask).ConfigureAwait(false);
            if (completed == timeoutTask)
            {
                var decision = await timeoutTask.ConfigureAwait(false);
                TryKillProcessTree(process);
                await process.WaitForExitAsync().ConfigureAwait(false);
                await Task.WhenAll(stdoutTask, stderrTask).ConfigureAwait(false);
                emit(ProgressKind.Failed, "タイムアウト", decision.Phase == DelegationTimeoutPhase.Startup ? "StartupTimeout" : "Stalled", $"猶予: {decision.EffectiveTimeout.TotalSeconds:0}秒", true);
                return new CursorExecutionResult(DelegationTimeoutExitCode, decision);
            }

            await processTask.ConfigureAwait(false);
            await Task.WhenAll(stdoutTask, stderrTask).ConfigureAwait(false);
            return new CursorExecutionResult(process.ExitCode, null);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            TryKillProcessTree(process);
            if (!process.HasExited) { await process.WaitForExitAsync().ConfigureAwait(false); }
            await Task.WhenAll(stdoutTask, stderrTask).ConfigureAwait(false);
            return new CursorExecutionResult(TrayCancellationExitCode, null);
        }
        finally
        {
            timeoutCancellation.Cancel();
            try { await timeoutTask.ConfigureAwait(false); }
            catch (OperationCanceledException) { }
            killRegistration.Dispose();
        }
    }

    private static async Task<DelegationTimeoutDecision> MonitorTimeoutAsync(
        Process process,
        DelegationProgressTracker tracker,
        Action<ProgressKind, string, string, string?, bool> emit,
        CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(1));
        while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
        {
            var decision = tracker.GetTimeoutDecision(DateTimeOffset.UtcNow);
            if (!decision.IsTimedOut || process.HasExited) { continue; }
            emit(ProgressKind.Warning, "タイムアウト監視", decision.Phase == DelegationTimeoutPhase.Startup ? "StartupTimeoutを検出しました" : "Stalledを検出しました", $"最終出力: {decision.LastOutputAt:O}", false);
            return decision;
        }

        throw new OperationCanceledException(cancellationToken);
    }

    private static void TryKillProcessTree(Process process)
    {
        try
        {
            if (!process.HasExited) { process.Kill(entireProcessTree: true); }
        }
        catch
        {
            // 終了競合は最終artifactで報告します。
        }
    }

    private static async Task PumpLinesAsync(StreamReader reader, Func<string, Task> handleLine)
    {
        string? line;
        while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) is not null)
        {
            await handleLine(line).ConfigureAwait(false);
        }
    }

    private static ProgressViewerProcess StartProgressViewer(DelegateOptions options, string pipeName, string controlPipeName, string artifactPath)
    {
        var executable = AiProcessRunner.ResolveProgressViewerExecutable(options.ProgressExecutable);
        if (!File.Exists(executable))
        {
            return new ProgressViewerProcess(null, false, $"ビューア実行ファイルが見つかりません: {executable}");
        }
        try
        {
            var startInfo = new ProcessStartInfo(executable) { UseShellExecute = true };
            startInfo.ArgumentList.Add("--pipe");
            startInfo.ArgumentList.Add(pipeName);
            startInfo.ArgumentList.Add("--control-pipe");
            startInfo.ArgumentList.Add(controlPipeName);
            startInfo.ArgumentList.Add("--artifact-path");
            startInfo.ArgumentList.Add(artifactPath);
            startInfo.ArgumentList.Add("--title");
            startInfo.ArgumentList.Add("Cursor Implementation Agent");
            startInfo.ArgumentList.Add("--short-title");
            startInfo.ArgumentList.Add("Cursor Agent");
            startInfo.ArgumentList.Add("--waiting-text");
            startInfo.ArgumentList.Add("Cursorの説明を待っています");
            startInfo.ArgumentList.Add("--auto-close-seconds");
            startInfo.ArgumentList.Add(options.ProgressTestMode ? "2" : "10");
            return new ProgressViewerProcess(Process.Start(startInfo), true, null);
        }
        catch (Exception exception)
        {
            return new ProgressViewerProcess(null, false, exception.Message);
        }
    }

    private static async Task<ProgressViewerCloseResult> ConfirmProgressViewerAsync(bool testMode, ProgressViewerProcess viewer)
    {
        if (!testMode || !viewer.Started || viewer.Process is null)
        {
            return new ProgressViewerCloseResult(false, false);
        }
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            await viewer.Process.WaitForExitAsync(timeout.Token).ConfigureAwait(false);
            return new ProgressViewerCloseResult(true, false);
        }
        catch (OperationCanceledException)
        {
            return new ProgressViewerCloseResult(false, true);
        }
        finally
        {
            viewer.Process.Dispose();
        }
    }

    private static async Task WriteProgressTestResultAsync(string artifactPath, int cursorExitCode, int cliExitCode, ProgressViewerProcess viewer, ProgressViewerCloseResult result, bool terminalSent, ProgressKind? terminalKind)
    {
        var document = new
        {
            cursorExitCode,
            cliExitCode,
            viewerStarted = viewer.Started,
            viewerClosed = result.Closed,
            viewerCloseTimedOut = result.TimedOut,
            terminalEventSent = terminalSent,
            terminalKind = terminalKind?.ToString(),
            viewerError = viewer.Error
        };
        await File.WriteAllTextAsync(Path.Combine(artifactPath, "progress-test-result.json"), JsonSerializer.Serialize(document, new JsonSerializerOptions { WriteIndented = true }), new UTF8Encoding(false)).ConfigureAwait(false);
    }

    private static async Task<string?> SaveGitSnapshotAsync(string workspace, string artifactPath, string suffix)
    {
        string isRepositoryOutput;
        try
        {
            isRepositoryOutput = await RunCaptureAsync("git", ["-C", workspace, "rev-parse", "--is-inside-work-tree"]).ConfigureAwait(false);
        }
        catch (Exception exception)
        {
            await File.WriteAllTextAsync(Path.Combine(artifactPath, $"git-status-{suffix}.txt"), $"Git repository was not detected: {exception.Message}", new UTF8Encoding(false)).ConfigureAwait(false);
            return null;
        }

        var isRepository = isRepositoryOutput.Trim() == "true";
        if (!isRepository)
        {
            await File.WriteAllTextAsync(Path.Combine(artifactPath, $"git-status-{suffix}.txt"), "Git repository was not detected.", new UTF8Encoding(false)).ConfigureAwait(false);
            return null;
        }
        var status = await RunCaptureAsync("git", ["-C", workspace, "status", "--porcelain=v1", "--branch"]).ConfigureAwait(false);
        var stat = await RunCaptureAsync("git", ["-C", workspace, "diff", "--no-ext-diff", "--stat"]).ConfigureAwait(false);
        await File.WriteAllTextAsync(Path.Combine(artifactPath, $"git-status-{suffix}.txt"), status, new UTF8Encoding(false)).ConfigureAwait(false);
        await File.WriteAllTextAsync(Path.Combine(artifactPath, $"git-diff-{suffix}.stat.txt"), stat, new UTF8Encoding(false)).ConfigureAwait(false);
        return status;
    }

    private static async Task WriteCursorResultAsync(string artifactPath, string workspace, DelegateOptions options, DateTimeOffset startedAt, DateTimeOffset endedAt, int exitCode, CursorRunState state, string? beforeStatus, string? afterStatus, bool cancelledFromTray, DelegationRepositoryState? repositoryState, DelegationTimeoutDecision? timeoutDecision, DateTimeOffset? lastProgressAt, string? lastProgressEvent)
    {
        var difference = beforeStatus is null || afterStatus is null ? "Git repository was not detected." :
            string.Join(Environment.NewLine, afterStatus.Split('\n').Except(beforeStatus.Split('\n')));
        if (string.IsNullOrWhiteSpace(difference)) { difference = "No git-status line changed from the baseline."; }
        var cancellationSection = cancelledFromTray
            ? """

## Cancellation

- Source: tray menu
- Message: トレイメニューから実行がキャンセルされました
"""
            : string.Empty;
        var content = $"""
# Cursor Implementation Result

## Execution

- Workspace: {workspace}
- Model: {options.Model}
- Started: {startedAt:O}
- Ended: {endedAt:O}
- Exit code: {exitCode}
- Cancelled from tray: {cancelledFromTray}
- JSON parse warnings: {state.ParseFailures}
- Last progress at: {lastProgressAt?.ToString("O") ?? "None"}
- Last progress event: {lastProgressEvent ?? "なし"}
{cancellationSection}
## Repository

- Kind: {repositoryState?.RepositoryKind.ToString() ?? "Unknown"}
- Primary workspace: {repositoryState?.PrimaryWorkspace ?? "Unknown"}
- Effective workspace: {repositoryState?.EffectiveWorkspace ?? workspace}
- Baseline HEAD: {repositoryState?.BaselineHead ?? "Unknown"}
- Baseline branch: {repositoryState?.BaselineBranch ?? "Unknown"}
- Delegated worktree: {repositoryState?.DelegatedWorktree ?? "なし"}
- Isolation mode: {repositoryState?.IsolationMode ?? options.IsolationMode}

## Timeout

- Phase: {(timeoutDecision is null ? "None" : timeoutDecision.Phase.ToString())}
- Configured timeout seconds: {options.IdleTimeoutSeconds}
- Effective timeout seconds: {(timeoutDecision is null ? "None" : timeoutDecision.EffectiveTimeout.TotalSeconds.ToString("0"))}
- Last output at: {(timeoutDecision?.LastOutputAt is null ? "None" : timeoutDecision.LastOutputAt.Value.ToString("O"))}
- State: {(timeoutDecision is null ? "NotTimedOut" : timeoutDecision.Phase == DelegationTimeoutPhase.Startup ? "StartupTimeout" : "Stalled")}

## Cursor Result

{state.FinalResult ?? "Cursor did not emit a result event."}

## Cursor Final Message

{state.FinalMessage ?? "Cursor did not emit a final assistant message."}

## Git Status Difference From Baseline

~~~text
{difference}
~~~
""";
        await File.WriteAllTextAsync(Path.Combine(artifactPath, "cursor-result.md"), content, new UTF8Encoding(false)).ConfigureAwait(false);
    }

    private static async Task<string> RunCaptureAsync(string fileName, IReadOnlyList<string> arguments)
    {
        var startInfo = new ProcessStartInfo(fileName) { UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true };
        foreach (var argument in arguments) { startInfo.ArgumentList.Add(argument); }
        using var process = Process.Start(startInfo) ?? throw new InvalidOperationException($"{fileName}を開始できませんでした。");
        var output = await process.StandardOutput.ReadToEndAsync().ConfigureAwait(false);
        await process.WaitForExitAsync().ConfigureAwait(false);
        return output;
    }

    private static async Task<int> RunPassthroughAsync(ProcessInvocation invocation, IReadOnlyList<string> arguments)
    {
        using var process = new Process { StartInfo = CreateStartInfo(invocation, arguments) };
        process.Start();
        var stdout = PumpLinesAsync(process.StandardOutput, line => { Console.Out.WriteLine(line); return Task.CompletedTask; });
        var stderr = PumpLinesAsync(process.StandardError, line => { Console.Error.WriteLine(line); return Task.CompletedTask; });
        await Task.WhenAll(stdout, stderr, process.WaitForExitAsync()).ConfigureAwait(false);
        return process.ExitCode;
    }

    private static ProcessStartInfo CreateStartInfo(ProcessInvocation invocation, IReadOnlyList<string> arguments)
    {
        var startInfo = new ProcessStartInfo(invocation.FileName)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false),
            StandardErrorEncoding = new UTF8Encoding(false)
        };
        foreach (var prefix in invocation.PrefixArguments) { startInfo.ArgumentList.Add(prefix); }
        foreach (var argument in arguments) { startInfo.ArgumentList.Add(argument); }
        return startInfo;
    }

    private static ProcessInvocation ResolveCursorInvocation(string command)
    {
        var resolved = File.Exists(command) ? Path.GetFullPath(command) : FindOnPath(command);
        if (resolved is null) { throw new FileNotFoundException($"Cursor CLI command '{command}' が見つかりません。"); }
        if (Path.GetExtension(resolved).Equals(".ps1", StringComparison.OrdinalIgnoreCase))
        {
            return new ProcessInvocation("pwsh", ["-NoProfile", "-File", resolved], resolved);
        }
        if (Path.GetExtension(resolved).Equals(".cmd", StringComparison.OrdinalIgnoreCase) || Path.GetExtension(resolved).Equals(".bat", StringComparison.OrdinalIgnoreCase))
        {
            return new ProcessInvocation("cmd.exe", ["/d", "/c", resolved], resolved);
        }
        return new ProcessInvocation(resolved, [], resolved);
    }

    private static string? FindOnPath(string command)
    {
        var extensions = Path.HasExtension(command) ? new[] { string.Empty } : new[] { ".exe", ".ps1", ".cmd", ".bat", string.Empty };
        foreach (var directory in (Environment.GetEnvironmentVariable("PATH") ?? string.Empty).Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (var extension in extensions)
            {
                var candidate = Path.Combine(directory.Trim('"'), command + extension);
                if (File.Exists(candidate)) { return candidate; }
            }
        }
        return null;
    }

    private static string ToConsoleLine(ProgressEvent progressEvent)
    {
        var label = progressEvent.Kind switch
        {
            ProgressKind.Start => "START",
            ProgressKind.Search => "SEARCH",
            ProgressKind.Read => "READ",
            ProgressKind.Edit => "EDIT",
            ProgressKind.Write => "WRITE",
            ProgressKind.Execute => "EXEC",
            ProgressKind.Test => "TEST",
            ProgressKind.Warning => "WARNING",
            ProgressKind.Error => "ERROR",
            ProgressKind.Completed => "DONE",
            ProgressKind.Failed => "FAIL",
            ProgressKind.Cancelled => "CANCEL",
            _ => "TOOL"
        };
        return $"[Cursor][{label}] {progressEvent.Summary}{(string.IsNullOrWhiteSpace(progressEvent.Detail) ? string.Empty : $": {progressEvent.Detail}")}";
    }

    private sealed record ProcessInvocation(string FileName, IReadOnlyList<string> PrefixArguments, string DisplayName);
    private sealed record CursorExecutionResult(int ExitCode, DelegationTimeoutDecision? TimeoutDecision);
    private sealed record ProgressViewerProcess(Process? Process, bool Started, string? Error);
    private sealed record ProgressViewerCloseResult(bool Closed, bool TimedOut);
}
