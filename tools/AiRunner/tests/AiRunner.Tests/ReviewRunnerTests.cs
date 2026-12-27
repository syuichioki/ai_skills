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
    public void ValidateFindings_ExtractsJsonEvenAfterUnclosedBraceInPrecedingProse()
    {
        var raw = "PowerShell hashtable @{ note: 'unclosed {\"summary\":\"ok\",\"findings\":[]} end";

        var result = ReviewRunner.ValidateFindings(raw);

        Assert.Equal("ok", result.Summary);
        Assert.Empty(result.Findings);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_PrefersLastTurnOrConcatenatedResult()
    {
        var state = new CursorRunState
        {
            HasResult = true,
            ResultIsSuccess = true,
            LastAssistantTurnAfterTools = "{\"summary\":\"clean\",\"findings\":[]}",
            FinalResult = "Serena を初期化し、変更された実装と周辺ファイルを照合します。{\"summary\":\"clean\",\"findings\":[]}"
        };

        var json = ReviewRunner.SelectCursorFindingsCandidate(state);
        var validated = ReviewRunner.ValidateFindings(json);

        Assert.Equal("clean", validated.Summary);
        Assert.Empty(validated.Findings);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_ReportsMissingResultEventClearly()
    {
        var state = new CursorRunState
        {
            HasResult = false,
            FinalMessage = "Serena を初期化し、変更された実装と周辺ファイルを照合します。",
            LastAssistantTurnAfterTools = null,
            ParseFailures = 1
        };

        var ex = Assert.Throws<InvalidOperationException>(() =>
        {
            try
            {
                ReviewRunner.SelectCursorFindingsCandidate(state, "tool:ツール呼出し", 88, 24);
            }
            catch (Exception inner)
            {
                throw new InvalidOperationException(inner.Message, inner);
            }
        });

        Assert.Contains("result イベント", ex.Message);
        Assert.Contains("Serena を初期化し", ex.Message);
        Assert.Contains("1件", ex.Message);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_RejectsMissingResultOrErrorEvenWhenEarlierTurnHasJson()
    {
        var missingResultState = new CursorRunState
        {
            HasResult = false,
            LastAssistantTurnAfterTools = "{\"summary\":\"stale\",\"findings\":[]}",
            FinalMessage = "{\"summary\":\"stale\",\"findings\":[]}"
        };
        missingResultState.AssistantTurns.Add("{\"summary\":\"stale\",\"findings\":[]}");

        var missingEx = Assert.ThrowsAny<Exception>(() =>
            ReviewRunner.SelectCursorFindingsCandidate(missingResultState, "tool:ctx_execute", 25, 18, "permission required: context-mode__ctx_execute"));
        Assert.Contains("result イベント", missingEx.Message);
        Assert.Contains("permission required", missingEx.Message);

        var errorResultState = new CursorRunState
        {
            HasResult = true,
            ResultIsError = true,
            ResultIsSuccess = false,
            LastAssistantTurnAfterTools = "{\"summary\":\"stale\",\"findings\":[]}",
            FinalResult = "cursor failed"
        };
        var errorEx = Assert.ThrowsAny<Exception>(() =>
            ReviewRunner.SelectCursorFindingsCandidate(errorResultState, "result", 12, 2));
        Assert.Contains("エラー結果", errorEx.Message);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_PrefersLastTurnOverExampleJsonInConcatenatedResult()
    {
        var state = new CursorRunState
        {
            HasResult = true,
            ResultIsSuccess = true,
            LastAssistantTurnAfterTools = "{\"summary\":\"final-turn\",\"findings\":[]}",
            FinalResult = "Example: {\"summary\":\"example\",\"findings\":[]} {\"summary\":\"final-turn\",\"findings\":[]}"
        };
        state.AssistantTurns.Add("Example: {\"summary\":\"example\",\"findings\":[]}");
        state.AssistantTurns.Add("{\"summary\":\"final-turn\",\"findings\":[]}");

        var selected = ReviewRunner.SelectCursorFindingsCandidate(state);
        var validated = ReviewRunner.ValidateFindings(selected);

        Assert.Equal("final-turn", validated.Summary);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_PrefersLastJsonInFinalResultWhenLastTurnHasNoJson()
    {
        var state = new CursorRunState
        {
            HasResult = true,
            ResultIsSuccess = true,
            LastAssistantTurnAfterTools = "Done reviewing.",
            FinalResult = "Example: {\"summary\":\"example\",\"findings\":[]} Real: {\"summary\":\"real-final\",\"findings\":[]}"
        };
        state.AssistantTurns.Add("Example: {\"summary\":\"example\",\"findings\":[]}");
        state.AssistantTurns.Add("Done reviewing.");

        var selected = ReviewRunner.SelectCursorFindingsCandidate(state);
        var validated = ReviewRunner.ValidateFindings(selected);

        Assert.Equal("real-final", validated.Summary);
    }

    [Fact]
    public void SelectCursorFindingsCandidate_PrefersLastJsonInLastAssistantTurnAfterTools()
    {
        var state = new CursorRunState
        {
            HasResult = true,
            ResultIsSuccess = true,
            LastAssistantTurnAfterTools = "Example: {\"summary\":\"example\",\"findings\":[]} Real: {\"summary\":\"final-real\",\"findings\":[]}",
            FinalResult = "Example: {\"summary\":\"example\",\"findings\":[]} Real: {\"summary\":\"final-real\",\"findings\":[]}"
        };

        var selected = ReviewRunner.SelectCursorFindingsCandidate(state);
        var validated = ReviewRunner.ValidateFindings(selected);

        Assert.Equal("final-real", validated.Summary);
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

    [Fact]
    public void CursorReadOnlyMcpDenyRules_BlockMutatingToolsAndAllowReadOnlyTools()
    {
        static bool MatchesGlob(string pattern, string value)
        {
            var regex = "^" + System.Text.RegularExpressions.Regex.Escape(pattern).Replace("\\*", ".*") + "$";
            return System.Text.RegularExpressions.Regex.IsMatch(value, regex, System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        }

        string[] readOnlyTools =
        [
            "codegraph__codegraph_explore",
            "context-mode__ctx_execute",
            "context-mode__ctx_batch",
            "context-mode__ctx_index",
            "context-mode__ctx_search",
            "context-mode__ctx_resume",
            "context-mode__ctx_stats",
            "context-mode__ctx_doctor",
            "serena__find_symbol",
            "serena__find_referencing_symbols",
            "serena__get_symbols_overview",
            "context7__query-docs",
            "github__issue_read",
            "github__get_file_contents",
            "browser-reader__browser_get_text",
            "browser-reader__browser_list_tabs"
        ];
        foreach (var tool in readOnlyTools)
        {
            Assert.DoesNotContain(ReviewRunner.CursorReadOnlyMcpDenyRules, rule => MatchesGlob(rule, tool));
        }

        string[] mutatingTools =
        [
            "serena__replace_content",
            "serena__insert_after_symbol",
            "serena__rename_symbol",
            "serena__safe_delete_symbol",
            "serena__write_memory",
            "serena__edit_memory",
            "serena__delete_memory",
            "serena__execute_shell_command",
            "github__issue_write",
            "github__pull_request_review_write",
            "github__sub_issue_write",
            "github__close_issue",
            "slack__send_message",
            "slack__slack_send_message",
            "user-Slack__slack_send_message",
            "gmail__gmail_send_email",
            "mail__mail_trash_email",
            "mail__trash_email",
            "forum__post_reply",
            "context-mode__ctx_purge",
            "context-mode__ctx_upgrade"
        ];
        foreach (var tool in mutatingTools)
        {
            Assert.Contains(ReviewRunner.CursorReadOnlyMcpDenyRules, rule => MatchesGlob(rule, tool));
        }
    }

    [Theory]
    [InlineData("Usage: grok [OPTIONS]\n  --allow <RULE>\n  --deny <RULE>", true)]
    [InlineData("Usage: cursor-agent [options]\n  --print\n  --mode <mode>\n  --approve-mcps", false)]
    [InlineData("Usage: custom\n  --allow <RULE>", false)]
    [InlineData("Usage: custom\n  --deny <RULE>", false)]
    [InlineData("Usage: custom\n  --allowed-tools <TOOLS>\n  --denied-tools <TOOLS>", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void SupportsCursorPermissionRuleFlags_RequiresBothExactFlags(string? helpText, bool expected)
    {
        Assert.Equal(expected, ReviewRunner.SupportsCursorPermissionRuleFlags(helpText));
    }
}
