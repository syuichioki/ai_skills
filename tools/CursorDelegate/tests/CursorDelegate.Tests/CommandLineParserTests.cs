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

    private static string[] RequiredArguments(params string[] flags) =>
    [
        "--workspace", "C:\\workspace",
        "--brief-path", "C:\\brief.md",
        "--task-id", "parser-tests",
        .. flags
    ];
}
