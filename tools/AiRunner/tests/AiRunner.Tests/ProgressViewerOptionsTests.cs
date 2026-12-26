using AiRunner.Progress;
using Xunit;

namespace AiRunner.Tests;

public sealed class ProgressViewerOptionsTests
{
    [Fact]
    public void Parse_AllowsOptionalArtifactPathAndCustomTitles()
    {
        var options = ProgressViewerOptions.Parse([
            "--pipe", "p1",
            "--control-pipe", "c1",
            "--title", "Antigravity Review (high)",
            "--short-title", "Antigravity Review",
            "--waiting-text", "Antigravity の応答を待っています",
            "--tray-title", "Antigravity Review",
            "--auto-close-seconds", "10"
        ]);

        Assert.Null(options.ArtifactPath);
        Assert.Equal("Antigravity Review (high)", options.Title);
        Assert.Equal("Antigravity Review", options.ShortTitle);
        Assert.Equal("Antigravity の応答を待っています", options.WaitingText);
        Assert.Equal("Antigravity Review", options.EffectiveTrayTitle);
        Assert.Equal(10, options.AutoCloseSeconds);
    }

    [Fact]
    public void Parse_PreservesLegacyDefaults()
    {
        var options = ProgressViewerOptions.Parse([
            "--pipe", "p1",
            "--control-pipe", "c1",
            "--artifact-path", @"C:\artifacts\1"
        ]);

        Assert.Equal(@"C:\artifacts\1", options.ArtifactPath);
        Assert.Equal(ProgressViewerOptions.DefaultTitle, options.Title);
        Assert.Equal(ProgressViewerOptions.DefaultShortTitle, options.ShortTitle);
        Assert.Equal(ProgressViewerOptions.DefaultWaitingText, options.WaitingText);
    }
}
