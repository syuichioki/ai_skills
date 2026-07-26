using CursorDelegate.Cli;
using Xunit;

namespace CursorDelegate.Tests;

/// <summary>Cursor sandbox指定の公開CLI引数を検証します。</summary>
public sealed class CommandLineParserTests
{
    [Fact]
    public void SandboxEnabled_SetsExplicitSandboxMode()
    {
        var parsed = CommandLineParser.Parse(RequiredArguments("--sandbox-enabled"));

        Assert.NotNull(parsed.Options);
        Assert.True(parsed.Options.SandboxEnabled);
        Assert.False(parsed.Options.DisableSandbox);
    }

    [Fact]
    public void DisableSandbox_RemainsSupported()
    {
        var parsed = CommandLineParser.Parse(RequiredArguments("--disable-sandbox"));

        Assert.NotNull(parsed.Options);
        Assert.True(parsed.Options.DisableSandbox);
        Assert.False(parsed.Options.SandboxEnabled);
    }

    [Fact]
    public void ConflictingSandboxModes_AreRejected()
    {
        var exception = Assert.Throws<ArgumentException>(() =>
            CommandLineParser.Parse(RequiredArguments("--disable-sandbox", "--sandbox-enabled")));

        Assert.Contains("同時に指定できません", exception.Message);
    }

    [Fact]
    public void IsolationAndIdleTimeout_AreParsed()
    {
        var parsed = CommandLineParser.Parse(RequiredArguments(
            "--isolation-mode", "GitWorktree",
            "--idle-timeout-seconds", "360"));

        Assert.NotNull(parsed.Options);
        Assert.Equal("GitWorktree", parsed.Options.IsolationMode);
        Assert.Equal(360, parsed.Options.IdleTimeoutSeconds);
    }

    [Fact]
    public void InvalidIdleTimeout_IsRejected()
    {
        var exception = Assert.Throws<ArgumentException>(() =>
            CommandLineParser.Parse(RequiredArguments("--idle-timeout-seconds", "0")));

        Assert.Contains("正の整数", exception.Message);
    }

    [Fact]
    public void UseWorktree_MapsToGitWorktree()
    {
        var parsed = CommandLineParser.Parse(RequiredArguments("--use-worktree"));

        Assert.NotNull(parsed.Options);
        Assert.Equal("GitWorktree", parsed.Options.IsolationMode);
    }

    [Fact]
    public void UseWorktreeAndInPlace_AreRejected()
    {
        var exception = Assert.Throws<ArgumentException>(() =>
            CommandLineParser.Parse(RequiredArguments(
                "--use-worktree",
                "--isolation-mode", "InPlace")));

        Assert.Contains("同時に指定できません", exception.Message);
    }

    private static string[] RequiredArguments(params string[] flags) =>
    [
        "--workspace", "C:\\workspace",
        "--brief-path", "C:\\brief.md",
        "--task-id", "parser-tests",
        .. flags
    ];
}
