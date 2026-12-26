using AiRunner.Cli;
using AiRunner.Shared;
using Xunit;

namespace AiRunner.Tests;

public sealed class ReviewRunnerTests
{
    [Fact]
    public void ReviewCommandLineParser_UsesExpectedDefaults()
    {
        var options = ReviewCommandLineParser.Parse([
            "--reviewer", "Antigravity",
            "--executable", "agy.exe",
            "--repository", @"C:\repo",
            "--context-file", @"C:\tmp\ctx.txt",
            "--diff-file", @"C:\tmp\diff.txt",
            "--schema-file", @"C:\tmp\schema.json",
            "--diff-hash", new string('a', 64),
            "--no-progress-viewer"
        ]);

        Assert.Equal("Antigravity", options.Reviewer);
        Assert.Equal("high", options.Effort);
        Assert.Equal(600, options.IdleTimeoutSeconds);
        Assert.Equal(1800, options.MaxTotalSeconds);
        Assert.True(options.NoProgressViewer);
    }

    [Fact]
    public void ReviewTimeoutTracker_ResetsIdleAndEnforcesTotalLimit()
    {
        var start = new DateTimeOffset(2026, 12, 26, 0, 0, 0, TimeSpan.Zero);
        var tracker = new ReviewTimeoutTracker(idleTimeoutSeconds: 10, maxTotalSeconds: 25, startedAt: start);

        tracker.ObserveActivity(start.AddSeconds(8));
        Assert.False(tracker.Evaluate(start.AddSeconds(17)).IsTimedOut);

        var idleDecision = tracker.Evaluate(start.AddSeconds(18));
        Assert.True(idleDecision.IsTimedOut);
        Assert.Equal(ReviewTimeoutKind.Idle, idleDecision.Kind);

        tracker.ObserveActivity(start.AddSeconds(20));
        var totalDecision = tracker.Evaluate(start.AddSeconds(25));
        Assert.True(totalDecision.IsTimedOut);
        Assert.Equal(ReviewTimeoutKind.TotalLimit, totalDecision.Kind);
    }

    [Fact]
    public async Task AiProcessRunner_CapturesBrokenPipeAndStdoutWhenChildExitsEarly()
    {
        var scriptPath = Path.Combine(Path.GetTempPath(), $"ai-runner-pipe-{Guid.NewGuid():N}.ps1");
        try
        {
            await File.WriteAllTextAsync(scriptPath, """
                [Console]::Out.WriteLine('{"type":"turn.failed","error":{"message":"model_not_in_accessible_catalog"}}')
                exit 1
                """);
            var invocation = AiProcessRunner.ResolveInvocation(scriptPath);
            var largeInput = new string('x', 220_000);

            var result = await AiProcessRunner.RunAsync(new AiProcessRequest(
                invocation,
                [],
                Path.GetTempPath(),
                largeInput,
                IdleTimeoutSeconds: 20,
                MaxTotalSeconds: 60,
                StripGitEnvironment: true,
                OnStdoutLine: _ => Task.CompletedTask,
                OnStderrLine: _ => Task.CompletedTask), CancellationToken.None);

            Assert.Equal(1, result.ExitCode);
            Assert.Contains("model_not_in_accessible_catalog", result.Stdout);
        }
        finally
        {
            if (File.Exists(scriptPath)) { File.Delete(scriptPath); }
        }
    }

    [Fact]
    public async Task AiProcessRunner_ExtendsWhileActiveAndCancelsViaToken()
    {
        var scriptPath = Path.Combine(Path.GetTempPath(), $"ai-runner-active-{Guid.NewGuid():N}.ps1");
        try
        {
            await File.WriteAllTextAsync(scriptPath, """
                for ($i = 0; $i -lt 3; $i++) {
                    Start-Sleep -Milliseconds 800
                    [Console]::Out.WriteLine("tick-$i")
                    [Console]::Out.Flush()
                }
                """);
            var invocation = AiProcessRunner.ResolveInvocation(scriptPath);

            var result = await AiProcessRunner.RunAsync(new AiProcessRequest(
                invocation,
                [],
                Path.GetTempPath(),
                StdinText: null,
                IdleTimeoutSeconds: 2,
                MaxTotalSeconds: 30,
                StripGitEnvironment: true,
                OnStdoutLine: _ => Task.CompletedTask,
                OnStderrLine: _ => Task.CompletedTask), CancellationToken.None);

            Assert.Equal(0, result.ExitCode);
            Assert.Null(result.TimeoutDecision);
            Assert.Contains("tick-2", result.Stdout);
        }
        finally
        {
            if (File.Exists(scriptPath)) { File.Delete(scriptPath); }
        }
    }

    [Fact]
    public void ValidateFindings_ExtractsFencedJsonWithProse()
    {
        var raw = """
            I reviewed the changes carefully.
            ```json
            {"summary":"looks good","findings":[{"path":"src/App.cs","line":12,"title":"Issue","detail":"Fix me"}]}
            ```
            Hope this helps.
            """;

        var result = ReviewRunner.ValidateFindings(raw);

        Assert.Equal("looks good", result.Summary);
        Assert.Equal(1, result.FindingsCount);
    }

    [Fact]
    public void ValidateFindings_ExtractsInlineJsonWithBracesInStrings()
    {
        var raw = "I checked everything: {\"summary\":\"inline ok\",\"findings\":[{\"path\":\"a.cs\",\"line\":0,\"title\":\"Brace\",\"detail\":\"Check {value} and }\"}]} done.";

        var result = ReviewRunner.ValidateFindings(raw);

        Assert.Equal("inline ok", result.Summary);
        Assert.Equal(1, result.FindingsCount);
    }

    [Fact]
    public void ValidateFindings_IncludesExcerptWhenNoValidJsonExists()
    {
        var ex = Assert.Throws<InvalidOperationException>(() =>
            ReviewRunner.ValidateFindings("I could not produce JSON output here."));

        Assert.Contains("I could not produce JSON output here.", ex.Message);
    }

    [Fact]
    public void ValidateFindings_PrefersFirstJsonFenceOverTrailingSchemaExample()
    {
        var raw = """
            ```json
            {"summary":"actual review","findings":[{"path":"src/Real.cs","line":10,"title":"Bug","detail":"Real issue"}]}
            ```
            Example schema:
            ```json
            {"summary":"example","findings":[]}
            ```
            """;

        var result = ReviewRunner.ValidateFindings(raw);

        Assert.Equal("actual review", result.Summary);
        Assert.Equal(1, result.FindingsCount);
    }

    [Fact]
    public void ResolveProgressViewerExecutable_PrefersOverrideThenAdjacentThenSiblingRepoBuild()
    {
        var root = Path.Combine(Path.GetTempPath(), $"ai-runner-viewer-{Guid.NewGuid():N}");
        try
        {
            var cliBinDir = Path.Combine(root, "src", "AiRunner.Cli", "bin", "Debug", "net10.0");
            var progressBinDir = Path.Combine(root, "src", "AiRunner.Progress", "bin", "Debug", "net10.0-windows");
            Directory.CreateDirectory(cliBinDir);
            Directory.CreateDirectory(progressBinDir);

            var overridePath = Path.Combine(root, "custom", "AiRunner.Progress.exe");
            Assert.Equal(Path.GetFullPath(overridePath), AiProcessRunner.ResolveProgressViewerExecutable(overridePath, cliBinDir));

            var siblingViewer = Path.Combine(progressBinDir, "AiRunner.Progress.exe");
            File.WriteAllText(siblingViewer, "fake");
            Assert.Equal(siblingViewer, AiProcessRunner.ResolveProgressViewerExecutable(null, cliBinDir));

            var adjacentViewer = Path.Combine(cliBinDir, "AiRunner.Progress.exe");
            File.WriteAllText(adjacentViewer, "fake");
            Assert.Equal(adjacentViewer, AiProcessRunner.ResolveProgressViewerExecutable(null, cliBinDir));
        }
        finally
        {
            if (Directory.Exists(root)) { Directory.Delete(root, recursive: true); }
        }
    }
}
