using System.Diagnostics;
using CursorDelegate.Cli;
using Xunit;

namespace CursorDelegate.Tests;

public sealed class DelegationRepositorySessionTests
{
    [Fact]
    public async Task GitWorktree_CreatesIsolatedWorkspaceAndCanBeRemoved()
    {
        using var repository = TestGitRepository.Create();
        var artifact = Path.Combine(repository.Root, "artifacts", "task");

        var session = await DelegationRepositorySession.PrepareAsync(
            repository.Root,
            artifact,
            "GitWorktree");

        Assert.Equal(DelegationRepositoryKind.Git, session.State.RepositoryKind);
        Assert.True(session.State.PrimaryWasClean);
        Assert.NotEqual(
            Path.GetFullPath(repository.Root),
            Path.GetFullPath(session.EffectiveWorkspace));
        Assert.True(Directory.Exists(session.EffectiveWorkspace));
        Assert.Equal(0, RunGit(repository.Root, "status", "--porcelain=v1").ExitCode);

        await session.WriteStateAsync(artifact);
        Assert.True(File.Exists(Path.Combine(artifact, "delegation-repository-state.json")));
        var stateJson = await File.ReadAllTextAsync(Path.Combine(artifact, "delegation-repository-state.json"));
        Assert.Contains("\"RepositoryKind\": \"Git\"", stateJson);
        Assert.DoesNotContain("\"RepositoryKind\": 0", stateJson);

        await session.RemoveWorktreeAsync();
        Assert.False(Directory.Exists(session.EffectiveWorkspace));
    }

    [Fact]
    public async Task GitWorktree_RejectsDirtyPrimaryWithoutCreatingWorktree()
    {
        using var repository = TestGitRepository.Create();
        File.WriteAllText(Path.Combine(repository.Root, "untracked.txt"), "untracked");
        var artifact = Path.Combine(repository.Root, "artifacts", "task");

        var exception = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            DelegationRepositorySession.PrepareAsync(repository.Root, artifact, "Auto"));

        Assert.Contains("GIT_WORKSPACE_DIRTY", exception.Message);
        Assert.False(Directory.Exists(Path.Combine(artifact, "worktree")));
    }

    [Fact]
    public async Task InPlace_PreservesPrimaryWorkspaceForCompatibility()
    {
        using var repository = TestGitRepository.Create();
        var session = await DelegationRepositorySession.PrepareAsync(
            repository.Root,
            Path.Combine(repository.Root, "artifacts", "task"),
            "InPlace");

        Assert.Equal(DelegationRepositoryKind.Git, session.State.RepositoryKind);
        Assert.Equal(Path.GetFullPath(repository.Root), session.EffectiveWorkspace);
        Assert.Null(session.State.DelegatedWorktree);
    }

    [Fact]
    public async Task GitOperationInProgress_IsRejected()
    {
        using var repository = TestGitRepository.Create();
        File.WriteAllText(Path.Combine(repository.Root, ".git", "MERGE_HEAD"), "deadbeef");

        var exception = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            DelegationRepositorySession.PrepareAsync(
                repository.Root,
                Path.Combine(repository.Root, "artifacts", "task"),
                "GitWorktree"));

        Assert.Contains("GIT_OPERATION_IN_PROGRESS", exception.Message);
    }

    private sealed class TestGitRepository : IDisposable
    {
        private TestGitRepository(string root) => Root = root;

        public string Root { get; }

        public static TestGitRepository Create()
        {
            var root = Path.Combine(Path.GetTempPath(), "cursor-delegate-tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            RunGit(root, "init", "--initial-branch", "main").EnsureSuccess();
            RunGit(root, "config", "user.email", "cursor-delegate-tests@example.invalid").EnsureSuccess();
            RunGit(root, "config", "user.name", "Cursor Delegate Tests").EnsureSuccess();
            File.WriteAllText(Path.Combine(root, "tracked.txt"), "baseline");
            RunGit(root, "add", "tracked.txt").EnsureSuccess();
            RunGit(root, "commit", "-m", "baseline").EnsureSuccess();
            return new TestGitRepository(root);
        }

        public void Dispose()
        {
            if (Directory.Exists(Root))
            {
                foreach (var file in Directory.EnumerateFiles(Root, "*", SearchOption.AllDirectories))
                {
                    File.SetAttributes(file, FileAttributes.Normal);
                }
                foreach (var directory in Directory.EnumerateDirectories(Root, "*", SearchOption.AllDirectories))
                {
                    File.SetAttributes(directory, FileAttributes.Normal);
                }
                File.SetAttributes(Root, FileAttributes.Normal);
                Directory.Delete(Root, recursive: true);
            }
        }
    }

    private sealed record GitResult(int ExitCode, string StdOut, string StdErr)
    {
        public GitResult EnsureSuccess()
        {
            if (ExitCode != 0)
            {
                throw new InvalidOperationException($"git failed: {StdErr}");
            }

            return this;
        }
    }

    private static GitResult RunGit(string workingDirectory, params string[] arguments)
    {
        var startInfo = new ProcessStartInfo("git")
        {
            WorkingDirectory = workingDirectory,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        };
        foreach (var argument in arguments)
        {
            startInfo.ArgumentList.Add(argument);
        }

        using var process = Process.Start(startInfo)
            ?? throw new InvalidOperationException("gitを開始できませんでした。");
        var stdout = process.StandardOutput.ReadToEnd();
        var stderr = process.StandardError.ReadToEnd();
        process.WaitForExit();
        return new GitResult(process.ExitCode, stdout, stderr);
    }
}
