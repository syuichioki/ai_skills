using System.Diagnostics;
using System.ComponentModel;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace CursorDelegate.Cli;

/// <summary>委譲対象リポジトリの種別です。</summary>
public enum DelegationRepositoryKind
{
    Git,
    Svn,
    None
}

/// <summary>委譲開始時にartifactへ保存するリポジトリ状態です。</summary>
public sealed record DelegationRepositoryState(
    DelegationRepositoryKind RepositoryKind,
    string PrimaryWorkspace,
    string EffectiveWorkspace,
    string? BaselineHead,
    string? BaselineBranch,
    string? DelegatedWorktree,
    bool PrimaryWasClean,
    string IsolationMode);

/// <summary>Cursor実行用のGit専用worktreeを管理します。</summary>
public sealed class DelegationRepositorySession
{
    private DelegationRepositorySession(DelegationRepositoryState state)
    {
        State = state;
    }

    /// <summary>委譲開始時のリポジトリ状態です。</summary>
    public DelegationRepositoryState State { get; }

    /// <summary>Cursorへ渡す実効workspaceです。</summary>
    public string EffectiveWorkspace => State.EffectiveWorkspace;

    /// <summary>Git worktreeを作成し、dirtyなprimary workspaceを拒否します。</summary>
    public static async Task<DelegationRepositorySession> PrepareAsync(
        string primaryWorkspace,
        string artifactPath,
        string isolationMode,
        CancellationToken cancellationToken = default)
    {
        var primary = Path.GetFullPath(primaryWorkspace);
        var artifact = Path.GetFullPath(artifactPath);
        if (!Directory.Exists(primary))
        {
            throw new DirectoryNotFoundException($"Primary workspaceが見つかりません: {primary}");
        }

        var normalizedMode = NormalizeIsolationMode(isolationMode);
        var git = await RunAsync(primary, "git", ["rev-parse", "--is-inside-work-tree"], cancellationToken).ConfigureAwait(false);
        if (git.ExitCode == 0 && git.StdOut.Trim().Equals("true", StringComparison.OrdinalIgnoreCase))
        {
            await EnsureGitOperationNotInProgressAsync(primary, cancellationToken).ConfigureAwait(false);
            if (normalizedMode == "InPlace")
            {
                return new DelegationRepositorySession(await CreateGitStateAsync(primary, primary, null, false, normalizedMode, cancellationToken).ConfigureAwait(false));
            }

            return await PrepareGitWorktreeAsync(primary, artifact, normalizedMode, cancellationToken).ConfigureAwait(false);
        }

        var svn = await RunAsync(primary, "svn", ["info", "--show-item", "revision", primary], cancellationToken, allowMissingExecutable: true).ConfigureAwait(false);
        if (svn.ExitCode == 0)
        {
            throw new InvalidOperationException("SVN_NOT_SUPPORTED: SVN委譲は未実装です。タスク単位のcheckout方式をTODOで検討してください。");
        }

        if (normalizedMode == "InPlace")
        {
            var state = new DelegationRepositoryState(
                DelegationRepositoryKind.None,
                primary,
                primary,
                null,
                null,
                null,
                true,
                normalizedMode);
            return new DelegationRepositorySession(state);
        }

        throw new InvalidOperationException("GIT_REQUIRED: Git repositoryが見つからないため、専用worktreeを作成できません。SVNは未対応です。");
    }

    /// <summary>artifactへリポジトリ状態を書き込みます。</summary>
    public async Task WriteStateAsync(string artifactPath, CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(artifactPath);
        var json = JsonSerializer.Serialize(State, RepositoryStateJsonOptions.Create());
        await File.WriteAllTextAsync(Path.Combine(artifactPath, "delegation-repository-state.json"), json, new UTF8Encoding(false), cancellationToken).ConfigureAwait(false);
    }

    /// <summary>変更が残っていないGit worktreeだけを削除します。</summary>
    public async Task RemoveWorktreeAsync(CancellationToken cancellationToken = default)
    {
        if (State.RepositoryKind != DelegationRepositoryKind.Git || string.IsNullOrWhiteSpace(State.DelegatedWorktree))
        {
            return;
        }

        var status = await RunAsync(State.PrimaryWorkspace, "git", ["status", "--porcelain=v1", "--untracked-files=all"], cancellationToken).ConfigureAwait(false);
        if (status.ExitCode != 0)
        {
            throw new InvalidOperationException($"Git statusの取得に失敗しました: {status.StdErr}");
        }

        var worktreeStatus = await RunAsync(State.DelegatedWorktree, "git", ["status", "--porcelain=v1", "--untracked-files=all"], cancellationToken).ConfigureAwait(false);
        if (worktreeStatus.ExitCode != 0)
        {
            throw new InvalidOperationException($"Delegated worktreeのstatus取得に失敗しました: {worktreeStatus.StdErr}");
        }

        if (!string.IsNullOrWhiteSpace(worktreeStatus.StdOut))
        {
            throw new InvalidOperationException("WORKTREE_NOT_CLEAN: 変更が残っているため、worktreeを削除しません。");
        }

        var result = await RunAsync(State.PrimaryWorkspace, "git", ["worktree", "remove", State.DelegatedWorktree], cancellationToken).ConfigureAwait(false);
        if (result.ExitCode != 0)
        {
            throw new InvalidOperationException($"Git worktreeの削除に失敗しました: {result.StdErr}");
        }
    }

    private static async Task<DelegationRepositorySession> PrepareGitWorktreeAsync(
        string primary,
        string artifact,
        string isolationMode,
        CancellationToken cancellationToken)
    {
        var baseline = await CreateGitStateAsync(primary, primary, null, false, isolationMode, cancellationToken).ConfigureAwait(false);
        if (!baseline.PrimaryWasClean)
        {
            throw new InvalidOperationException("GIT_WORKSPACE_DIRTY: primary workspaceに未確定の変更があります。自動stash・自動commit・自動revertは行いません。");
        }

        var worktree = Path.Combine(artifact, "worktree");
        if (Directory.Exists(worktree) || File.Exists(worktree))
        {
            throw new InvalidOperationException($"Delegated worktreeのパスが既に存在します: {worktree}");
        }

        Directory.CreateDirectory(artifact);
        var add = await RunAsync(primary, "git", ["worktree", "add", "--detach", worktree, baseline.BaselineHead!], cancellationToken).ConfigureAwait(false);
        if (add.ExitCode != 0)
        {
            throw new InvalidOperationException($"Git worktreeの作成に失敗しました: {add.StdErr}");
        }

        var state = baseline with
        {
            EffectiveWorkspace = worktree,
            DelegatedWorktree = worktree
        };
        return new DelegationRepositorySession(state);
    }

    private static async Task<DelegationRepositoryState> CreateGitStateAsync(
        string primary,
        string effective,
        string? worktree,
        bool primaryWasClean,
        string isolationMode,
        CancellationToken cancellationToken)
    {
        var head = await RunRequiredAsync(primary, "git", ["rev-parse", "HEAD"], cancellationToken).ConfigureAwait(false);
        var branch = await RunRequiredAsync(primary, "git", ["symbolic-ref", "--quiet", "--short", "HEAD"], cancellationToken, allowFailure: true).ConfigureAwait(false);
        var status = await RunRequiredAsync(primary, "git", ["status", "--porcelain=v1", "--untracked-files=all"], cancellationToken).ConfigureAwait(false);
        return new DelegationRepositoryState(
            DelegationRepositoryKind.Git,
            primary,
            effective,
            head.StdOut.Trim(),
            string.IsNullOrWhiteSpace(branch.StdOut) ? null : branch.StdOut.Trim(),
            worktree,
            string.IsNullOrWhiteSpace(status.StdOut),
            isolationMode);
    }

    private static async Task EnsureGitOperationNotInProgressAsync(
        string primary,
        CancellationToken cancellationToken)
    {
        var gitDirectoryResult = await RunRequiredAsync(primary, "git", ["rev-parse", "--git-dir"], cancellationToken).ConfigureAwait(false);
        var gitDirectory = gitDirectoryResult.StdOut.Trim();
        if (!Path.IsPathRooted(gitDirectory))
        {
            gitDirectory = Path.GetFullPath(Path.Combine(primary, gitDirectory));
        }

        var inProgressMarkers = new[]
        {
            "MERGE_HEAD",
            "CHERRY_PICK_HEAD",
            "REVERT_HEAD",
            "rebase-merge",
            "rebase-apply"
        };
        var marker = inProgressMarkers.FirstOrDefault(name =>
            File.Exists(Path.Combine(gitDirectory, name)) || Directory.Exists(Path.Combine(gitDirectory, name)));
        if (marker is not null)
        {
            throw new InvalidOperationException($"GIT_OPERATION_IN_PROGRESS: Gitの{marker}が存在するため委譲を開始しません。merge/rebase/conflictを完了または中止してから再実行してください。");
        }
    }

    private static string NormalizeIsolationMode(string isolationMode) => isolationMode.Trim().ToLowerInvariant() switch
    {
        "auto" => "GitWorktree",
        "gitworktree" => "GitWorktree",
        "inplace" => "InPlace",
        _ => throw new ArgumentException("IsolationModeはAuto、GitWorktree、InPlaceのいずれかです。", nameof(isolationMode))
    };

    private static async Task<CommandResult> RunRequiredAsync(
        string workingDirectory,
        string fileName,
        IReadOnlyList<string> arguments,
        CancellationToken cancellationToken,
        bool allowFailure = false)
    {
        var result = await RunAsync(workingDirectory, fileName, arguments, cancellationToken, allowMissingExecutable: false).ConfigureAwait(false);
        if (!allowFailure && result.ExitCode != 0)
        {
            throw new InvalidOperationException($"{fileName} {string.Join(' ', arguments)}に失敗しました: {result.StdErr}");
        }

        return result;
    }

    private static async Task<CommandResult> RunAsync(
        string workingDirectory,
        string fileName,
        IReadOnlyList<string> arguments,
        CancellationToken cancellationToken,
        bool allowMissingExecutable = false)
    {
        var startInfo = new ProcessStartInfo(fileName)
        {
            WorkingDirectory = workingDirectory,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false),
            StandardErrorEncoding = new UTF8Encoding(false)
        };
        foreach (var argument in arguments) { startInfo.ArgumentList.Add(argument); }

        Process? process;
        try
        {
            process = Process.Start(startInfo);
        }
        catch (Win32Exception) when (allowMissingExecutable)
        {
            return new CommandResult(-1, string.Empty, "実行ファイルが見つかりません。");
        }

        if (process is null)
        {
            throw new InvalidOperationException($"{fileName}を開始できませんでした。");
        }

        using (process)
        {
            var stdoutTask = process.StandardOutput.ReadToEndAsync(cancellationToken);
            var stderrTask = process.StandardError.ReadToEndAsync(cancellationToken);
            await process.WaitForExitAsync(cancellationToken).ConfigureAwait(false);
            return new CommandResult(process.ExitCode, await stdoutTask.ConfigureAwait(false), await stderrTask.ConfigureAwait(false));
        }
    }

    private sealed record CommandResult(int ExitCode, string StdOut, string StdErr);
}

/// <summary>PowerShell finalizerと互換なrepository state JSONオプションです。</summary>
internal static class RepositoryStateJsonOptions
{
    private static readonly JsonSerializerOptions Options = CreateOptions();

    public static JsonSerializerOptions Create() => Options;

    private static JsonSerializerOptions CreateOptions()
    {
        var options = new JsonSerializerOptions { WriteIndented = true };
        options.Converters.Add(new JsonStringEnumConverter());
        return options;
    }
}
