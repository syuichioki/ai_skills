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

    [Fact]
    public async Task CursorReviewDiffPreparer_KeepsSmallDiffUnsplitAndWritesIndex()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-small-{Guid.NewGuid():N}");
        try
        {
            var diff = """
                # Unstaged changes relative to the index
                diff --git a/src/App.cs b/src/App.cs
                index 1111111..2222222 100644
                --- a/src/App.cs
                +++ b/src/App.cs
                @@ -1,2 +1,3 @@
                 class App {
                +    // added line
                 }
                """.Replace("\r\n", "\n") + "\n";

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "review context text",
                diff,
                ["src/App.cs"]);

            Assert.False(prepared.IsSplit);
            Assert.Null(prepared.DiffsDirectory);
            Assert.Empty(prepared.Chunks);
            Assert.False(Directory.Exists(Path.Combine(tempDir, "diffs")));
            Assert.True(File.Exists(prepared.ContextPath));
            Assert.True(File.Exists(prepared.DiffPath));
            Assert.True(File.Exists(prepared.IndexPath));
            Assert.Equal(diff, await File.ReadAllTextAsync(prepared.DiffPath));
            Assert.Equal("review context text", await File.ReadAllTextAsync(prepared.ContextPath));

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("src/App.cs", index);
            Assert.Contains("fits in one Read call", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_SplitsLargeMultiFileDiffIntoPackedChunksUnderLimit()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-multi-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            var targetPaths = new List<string>();

            sb.AppendLine("# Staged changes");
            for (var i = 1; i <= 5; i++)
            {
                var path = $"src/file_{i:00}.cs";
                targetPaths.Add(path);
                AppendSyntheticDiffEntry(sb, path, 95);
            }

            sb.AppendLine("# Unstaged changes relative to the index");
            for (var i = 6; i <= 9; i++)
            {
                var path = $"src/file_{i:00}.cs";
                targetPaths.Add(path);
                AppendSyntheticDiffEntry(sb, path, 95);
            }

            // 削除ファイル（+++ /dev/null）とスペース＋日本語ファイル名（untracked）
            targetPaths.Add("src/deleted.cs");
            sb.AppendLine("diff --git a/src/deleted.cs b/src/deleted.cs");
            sb.AppendLine("deleted file mode 100644");
            sb.AppendLine("--- a/src/deleted.cs");
            sb.AppendLine("+++ /dev/null");
            sb.AppendLine("@@ -1,4 +0,0 @@");
            sb.AppendLine("-line1");
            sb.AppendLine("-line2");
            sb.AppendLine("-line3");
            sb.AppendLine("-line4");

            sb.AppendLine("# Untracked file");
            var jpPath = "docs/日本語 ファイル.md";
            targetPaths.Add(jpPath);
            sb.AppendLine($"diff --git a/dev/null b/{jpPath}");
            sb.AppendLine("new file mode 100644");
            sb.AppendLine("--- /dev/null");
            sb.AppendLine($"+++ b/{jpPath}");
            sb.AppendLine("@@ -0,0 +1,120 @@");
            for (var line = 1; line <= 120; line++)
            {
                sb.AppendLine($"+jp line {line}");
            }

            // 合計 11 ファイル / 1,200 行超
            targetPaths.Add("src/extra_12.cs");
            AppendSyntheticDiffEntry(sb, "src/extra_12.cs", 120);

            var fullDiff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "multi-file context",
                fullDiff,
                targetPaths,
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.NotNull(prepared.DiffsDirectory);
            Assert.True(prepared.Chunks.Count >= 2);
            // 小さいファイルは同一チャンクへパッキングされてファイル数未満になる
            Assert.True(prepared.Chunks.Count < targetPaths.Count);
            Assert.Equal(fullDiff, await File.ReadAllTextAsync(prepared.DiffPath));

            var combinedChunks = new System.Text.StringBuilder();
            foreach (var chunk in prepared.Chunks)
            {
                var lines = (await File.ReadAllLinesAsync(chunk.FullPath)).Length;
                Assert.True(lines <= CursorReviewDiffPreparer.DefaultMaxChunkLines, $"{chunk.RelativePath} had {lines} lines");
                Assert.Equal(lines, chunk.LineCount);
                combinedChunks.AppendLine(await File.ReadAllTextAsync(chunk.FullPath));
            }

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            var combinedText = combinedChunks.ToString();
            foreach (var path in targetPaths)
            {
                Assert.Contains(path, index);
                Assert.Contains(path, combinedText);
            }
            Assert.Contains("Do NOT read the unsplit `review.diff`", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_SplitsSingleOversizedFileWithHeaderCarryover()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-single-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("diff --git a/src/Giant.cs b/src/Giant.cs");
            sb.AppendLine("index 1111111..2222222 100644");
            sb.AppendLine("--- a/src/Giant.cs");
            sb.AppendLine("+++ b/src/Giant.cs");

            var expectedAddedLines = new List<string>();
            // 複数ハンク（各 300 行）
            for (var hunk = 0; hunk < 3; hunk++)
            {
                sb.AppendLine($"@@ -0,0 +{hunk * 300 + 1},300 @@");
                for (var i = 1; i <= 300; i++)
                {
                    var line = $"+// hunk-{hunk}-line-{i}";
                    expectedAddedLines.Add(line);
                    sb.AppendLine(line);
                }
            }

            // 単一巨大ハンク（950 行）
            sb.AppendLine("@@ -0,0 +901,950 @@");
            for (var i = 1; i <= 950; i++)
            {
                var line = $"+// giant-hunk-line-{i}";
                expectedAddedLines.Add(line);
                sb.AppendLine(line);
            }

            var diff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "oversized single file",
                diff,
                ["src/Giant.cs"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.True(prepared.Chunks.Count >= 3);

            var actualAddedLines = new List<string>();
            for (var i = 0; i < prepared.Chunks.Count; i++)
            {
                var chunk = prepared.Chunks[i];
                var lines = await File.ReadAllLinesAsync(chunk.FullPath);
                Assert.True(lines.Length <= CursorReviewDiffPreparer.DefaultMaxChunkLines, $"{chunk.RelativePath} had {lines.Length} lines");
                Assert.StartsWith($"# Part {i + 1}/{prepared.Chunks.Count} of src/Giant.cs", lines[0]);
                Assert.Contains(lines, l => l == "diff --git a/src/Giant.cs b/src/Giant.cs");

                foreach (var line in lines)
                {
                    if (line.StartsWith("+") && !line.StartsWith("+++ "))
                    {
                        actualAddedLines.Add(line);
                    }
                }
            }

            Assert.Equal(expectedAddedLines.Count, actualAddedLines.Count);
            Assert.Equal(expectedAddedLines, actualAddedLines);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public void ParseCursorCliCapabilities_DetectsOptionalGrokAndStockCursorFlags()
    {
        var grokHelp = """
            Usage: grok [OPTIONS] [PROMPT]
                  --allow <RULE>
                  --deny <RULE>
                  --no-memory
                  --no-subagents
                  --rules <RULES>
            """;
        var grokCaps = ReviewRunner.ParseCursorCliCapabilities(grokHelp);
        Assert.True(grokCaps.SupportsPermissionRuleFlags);
        Assert.True(grokCaps.SupportsNoMemory);
        Assert.True(grokCaps.SupportsNoSubagents);
        Assert.True(grokCaps.SupportsRules);

        var stockHelp = """
            Usage: cursor-agent [options] [prompt]
              --print
              --mode <mode>
              --approve-mcps
            """;
        var stockCaps = ReviewRunner.ParseCursorCliCapabilities(stockHelp);
        Assert.False(stockCaps.SupportsPermissionRuleFlags);
        Assert.False(stockCaps.SupportsNoMemory);
        Assert.False(stockCaps.SupportsNoSubagents);
        Assert.False(stockCaps.SupportsRules);
    }

    [Fact]
    public void BuildCursorPrompt_InstructsSplitDiffReadWhenSplitAndPreservesMcpContract()
    {
        var tempDir = @"C:\tmp\review-run";
        var unsplit = new CursorPreparedReviewFiles(
            Path.Combine(tempDir, "review-context.md"),
            Path.Combine(tempDir, "review.diff"),
            Path.Combine(tempDir, "review-index.md"),
            DiffsDirectory: null,
            Chunks: [],
            TargetPaths: ["a.cs"],
            TotalLines: 120,
            MaxChunkLines: 800,
            IsSplit: false);
        var unsplitPrompt = ReviewRunner.BuildCursorPrompt(tempDir, unsplit);
        Assert.Contains("review-context.md", unsplitPrompt);
        Assert.Contains("review-index.md", unsplitPrompt);
        Assert.Contains("review.diff", unsplitPrompt);
        Assert.Contains("read-only MCP tools", unsplitPrompt);
        Assert.DoesNotContain("invoke any MCP tools", unsplitPrompt);

        var split = unsplit with
        {
            DiffsDirectory = Path.Combine(tempDir, "diffs"),
            Chunks =
            [
                new CursorDiffChunk("diffs/part-01.diff", Path.Combine(tempDir, "diffs", "part-01.diff"), 700, ["a.cs"], 300, 10),
                new CursorDiffChunk("diffs/part-02.diff", Path.Combine(tempDir, "diffs", "part-02.diff"), 500, ["b.cs"], 200, 5)
            ],
            TargetPaths = ["a.cs", "b.cs"],
            TotalLines = 1200,
            IsSplit = true
        };
        var splitPrompt = ReviewRunner.BuildCursorPrompt(tempDir, split);
        Assert.Contains("review-context.md", splitPrompt);
        Assert.Contains("review-index.md", splitPrompt);
        Assert.Contains("ALL 2 split diff file(s)", splitPrompt);
        Assert.Contains("do not read the unsplit review.diff", splitPrompt);
        Assert.Contains("read-only MCP tools", splitPrompt);
        Assert.DoesNotContain("invoke any MCP tools", splitPrompt);
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_PreservesCombinedConflictDiffsBeforeGitDiffs()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-conflict-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("diff --cc conflict.txt");
            sb.AppendLine("index 1111111,2222222..0000000");
            sb.AppendLine("--- a/conflict.txt");
            sb.AppendLine("+++ b/conflict.txt");
            sb.AppendLine("@@@ -1,2 -1,2 +1,5 @@@");
            sb.AppendLine(" common");
            sb.AppendLine("++<<<<<<< HEAD");
            sb.AppendLine(" +ours");
            sb.AppendLine("++=======");
            sb.AppendLine("+ theirs");
            sb.AppendLine("++>>>>>>> feature");
            sb.AppendLine("diff --combined merged.txt");
            sb.AppendLine("index 3333333,4444444..0000000");
            sb.AppendLine("@@@ -1,1 -1,1 +1,2 @@@");
            sb.AppendLine(" base");
            sb.AppendLine("++combined-line");
            AppendSyntheticDiffEntry(sb, "src/normal.cs", 820);

            var diff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "conflict context",
                diff,
                ["conflict.txt", "merged.txt", "src/normal.cs"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            var combinedText = string.Concat(await Task.WhenAll(prepared.Chunks.Select(c => File.ReadAllTextAsync(c.FullPath))));
            Assert.Contains("diff --cc conflict.txt", combinedText);
            Assert.Contains("++<<<<<<< HEAD", combinedText);
            Assert.Contains("diff --combined merged.txt", combinedText);
            Assert.Contains("++combined-line", combinedText);

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("conflict.txt", index);
            Assert.Contains("merged.txt", index);
            Assert.Contains("src/normal.cs", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_SplitsHugeReviewIndexAndPromptIncludesChunkRange()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-index-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            var targetPaths = new List<string>();
            sb.AppendLine("# Unstaged changes relative to the index");
            for (var i = 1; i <= 40; i++)
            {
                var path = $"src/module_{i:00}.cs";
                targetPaths.Add(path);
                AppendSyntheticDiffEntry(sb, path, 25);
            }

            var diff = sb.ToString().Replace("\r\n", "\n");
            var maxChunkLines = 35;
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "huge index context",
                diff,
                targetPaths,
                maxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.NotEmpty(prepared.ContinuationIndexPaths);

            var allIndexTexts = new System.Text.StringBuilder();
            var firstIndexLines = await File.ReadAllLinesAsync(prepared.IndexPath);
            Assert.True(firstIndexLines.Length <= maxChunkLines, $"review-index.md had {firstIndexLines.Length} lines");
            allIndexTexts.AppendLine(string.Join('\n', firstIndexLines));

            foreach (var contRel in prepared.ContinuationIndexPaths)
            {
                var contLines = await File.ReadAllLinesAsync(Path.Combine(tempDir, contRel));
                Assert.True(contLines.Length <= maxChunkLines, $"{contRel} had {contLines.Length} lines");
                allIndexTexts.AppendLine(string.Join('\n', contLines));
            }

            var combinedIndex = allIndexTexts.ToString();
            foreach (var path in targetPaths)
            {
                Assert.Contains(path, combinedIndex);
            }

            var prompt = ReviewRunner.BuildCursorPrompt(tempDir, prepared);
            Assert.Contains(prepared.Chunks[0].RelativePath, prompt);
            Assert.Contains(prepared.Chunks[^1].RelativePath, prompt);
            Assert.Contains(prepared.ContinuationIndexPaths[0], prompt);
            Assert.Contains(prepared.ContinuationIndexPaths[^1], prompt);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public void EvaluateCursorCliCapabilitiesProbe_DisablesAllFlagsOnNonZeroExitCode()
    {
        var helpText = "--allow <RULE>\n--deny <RULE>\n--no-memory\n--no-subagents\n--rules <RULES>";
        var failingProbe = new AiProcessResult(
            ExitCode: 1,
            Stdout: helpText,
            Stderr: string.Empty,
            StdinWriteError: null,
            Cancelled: false,
            TimeoutDecision: null,
            Elapsed: TimeSpan.FromMilliseconds(50));
        var failingCaps = ReviewRunner.EvaluateCursorCliCapabilitiesProbe(failingProbe);
        Assert.False(failingCaps.SupportsPermissionRuleFlags);
        Assert.False(failingCaps.SupportsNoMemory);
        Assert.False(failingCaps.SupportsNoSubagents);
        Assert.False(failingCaps.SupportsRules);

        var okProbe = failingProbe with { ExitCode = 0 };
        var okCaps = ReviewRunner.EvaluateCursorCliCapabilitiesProbe(okProbe);
        Assert.True(okCaps.SupportsPermissionRuleFlags);
        Assert.True(okCaps.SupportsNoMemory);
        Assert.True(okCaps.SupportsNoSubagents);
        Assert.True(okCaps.SupportsRules);
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_AddsAccurateContinuationHunkHeadersWhenSplittingGiantHunk()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-hunk-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("diff --git a/src/BigHunk.cs b/src/BigHunk.cs");
            sb.AppendLine("index 1111111..2222222 100644");
            sb.AppendLine("--- a/src/BigHunk.cs");
            sb.AppendLine("+++ b/src/BigHunk.cs");
            sb.AppendLine("@@ -10,40 +20,40 @@");
            // bodyBudget = maxChunkLines(30) - 1("# Part") - 4(header) = 25 -> 1st slice has header + 24 body lines
            for (var i = 1; i <= 12; i++)
            {
                sb.AppendLine($" ctx-{i}");
            }
            for (var i = 1; i <= 6; i++)
            {
                sb.AppendLine($"-old-{i}");
            }
            for (var i = 1; i <= 6; i++)
            {
                sb.AppendLine($"+new-{i}");
            }
            // 上記 24 行の後、oldLine = 10 + 12 + 6 = 28、newLine = 20 + 12 + 6 = 38
            sb.AppendLine(" ctx-after");
            sb.AppendLine("-old-after");
            sb.AppendLine("+new-after-1");
            sb.AppendLine("+new-after-2");

            var diff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "continued hunk context",
                diff,
                ["src/BigHunk.cs"],
                maxChunkLines: 30);

            Assert.True(prepared.IsSplit);
            Assert.Equal(2, prepared.Chunks.Count);

            var part1Lines = await File.ReadAllLinesAsync(prepared.Chunks[0].FullPath);
            var part2Lines = await File.ReadAllLinesAsync(prepared.Chunks[1].FullPath);
            Assert.True(part1Lines.Length <= 30, $"part-01 had {part1Lines.Length} lines");
            Assert.True(part2Lines.Length <= 30, $"part-02 had {part2Lines.Length} lines");
            Assert.Contains(part2Lines, l => l == "@@ -28,2 +38,3 @@ (continued)");
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_UnescapesGitQuotedUtf8Paths()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-quote-{Guid.NewGuid():N}");
        try
        {
            // "日本語.txt" の UTF-8 8進エスケープ
            var quotedPath = "\"b/\\346\\227\\245\\346\\234\\254\\350\\252\\236.txt\"";
            var quotedRename = "\"docs/\\346\\224\\271\\345\\220\\215 \\\"A\\\".md\"";
            var diff = string.Join('\n',
                "# Unstaged changes relative to the index",
                $"diff --git \"a/\\346\\227\\245\\346\\234\\254\\350\\252\\236.txt\" {quotedPath}",
                "index 1111111..2222222 100644",
                "--- \"a/\\346\\227\\245\\346\\234\\254\\350\\252\\236.txt\"",
                $"+++ {quotedPath}",
                "@@ -1 +1,2 @@",
                " existing",
                "+added",
                $"diff --git \"a/old.md\" {quotedRename}",
                "similarity index 100%",
                "rename from old.md",
                $"rename to {quotedRename}") + "\n";

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "quoted utf8 path context",
                diff,
                targetPaths: []);

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("日本語.txt", index);
            Assert.Contains("docs/改名 \"A\".md", index);
            Assert.DoesNotContain("\\346\\227\\245", index);
            Assert.Equal("日本語.txt", CursorReviewDiffPreparer.UnescapeGitQuotedPath("\"\\346\\227\\245\\346\\234\\254\\350\\252\\236.txt\""));
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_CountsAddedPlusPlusAndRemovedMinusMinusLinesInsideHunks()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-counts-{Guid.NewGuid():N}");
        try
        {
            var diff = string.Join('\n',
                "# Unstaged changes relative to the index",
                "diff --git a/query.sql b/query.sql",
                "index 1111111..2222222 100644",
                "--- a/query.sql",
                "+++ b/query.sql",
                "@@ -1,2 +1,2 @@",
                "--- old SQL comment",
                "+++ added marker line",
                " SELECT 1;") + "\n";

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "count marker lines context",
                diff,
                ["query.sql"]);

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("| +1 / -1 |", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_PreservesSubmodulePreambleBeforeFirstDiffHeader()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-submodule-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("Submodule libs/foo 1111111..2222222:");
            sb.AppendLine("  > Bump foo to v2");
            sb.AppendLine("  > Fix timeout handling");
            AppendSyntheticDiffEntry(sb, "src/normal.cs", 820);

            var diff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "submodule preamble context",
                diff,
                ["src/normal.cs"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            var combinedChunks = string.Concat(await Task.WhenAll(prepared.Chunks.Select(c => File.ReadAllTextAsync(c.FullPath))));
            var subPos = combinedChunks.IndexOf("Submodule libs/foo 1111111..2222222:", StringComparison.Ordinal);
            var bumpPos = combinedChunks.IndexOf("  > Bump foo to v2", StringComparison.Ordinal);
            var filePos = combinedChunks.IndexOf("diff --git a/src/normal.cs b/src/normal.cs", StringComparison.Ordinal);
            Assert.True(subPos >= 0, "Submodule header missing from split chunks");
            Assert.True(bumpPos > subPos, "Submodule commit log missing or out of order");
            Assert.True(filePos > bumpPos, "Normal diff did not follow submodule entry");

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("libs/foo", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_SanitizesNewlinesInGitQuotedPathsToKeepPhysicalLineLimits()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-newlinepath-{Guid.NewGuid():N}");
        try
        {
            const int maxChunkLines = 25;
            var quotedPath = "\"b/dir/line1\\nline2\\rline3.txt\"";
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine($"diff --git \"a/dir/line1\\nline2\\rline3.txt\" {quotedPath}");
            sb.AppendLine("index 1111111..2222222 100644");
            sb.AppendLine("--- \"a/dir/line1\\nline2\\rline3.txt\"");
            sb.AppendLine($"+++ {quotedPath}");
            sb.AppendLine("@@ -1,0 +1,40 @@");
            for (var i = 1; i <= 40; i++)
            {
                sb.AppendLine($"+row-{i}");
            }

            var diff = sb.ToString().Replace("\r\n", "\n");
            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "newline path context",
                diff,
                targetPaths: [],
                maxChunkLines: maxChunkLines);

            Assert.True(prepared.IsSplit);
            foreach (var chunk in prepared.Chunks)
            {
                var raw = await File.ReadAllTextAsync(chunk.FullPath);
                var physicalLines = raw.Split('\n').Length - (raw.EndsWith('\n') ? 1 : 0);
                Assert.True(physicalLines <= maxChunkLines, $"{chunk.RelativePath} had {physicalLines} physical lines");
                Assert.Contains("dir/line1\\nline2\\rline3.txt", raw.Split('\n')[0]);
            }

            var indexRaw = await File.ReadAllTextAsync(prepared.IndexPath);
            var indexLines = indexRaw.Split('\n').Length - (indexRaw.EndsWith('\n') ? 1 : 0);
            Assert.True(indexLines <= maxChunkLines, $"review-index.md had {indexLines} physical lines");
            Assert.Contains("dir/line1\\nline2\\rline3.txt", indexRaw);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_PreservesTrailingCarriageReturnInCrlfToLfHunks()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-crlf-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.Append("# Unstaged changes relative to the index\n");
            sb.Append("diff --git a/crlf.txt b/crlf.txt\n");
            sb.Append("index 1111111..2222222 100644\n");
            sb.Append("--- a/crlf.txt\n");
            sb.Append("+++ b/crlf.txt\n");
            sb.Append("@@ -1,1 +1,1 @@\n");
            sb.Append("-hello\r\n");
            sb.Append("+hello\n");
            AppendSyntheticDiffEntry(sb, "src/filler.cs", 820);

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "crlf context",
                sb.ToString(),
                ["crlf.txt", "src/filler.cs"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            var firstChunkRaw = await File.ReadAllTextAsync(prepared.Chunks[0].FullPath);
            Assert.Contains("-hello\r\n", firstChunkRaw);
            Assert.Contains("+hello\n", firstChunkRaw);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_AdjustsZeroLineContinuationHunkStartLineCorrectly()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-zerorange-{Guid.NewGuid():N}");
        try
        {
            // maxChunkLines=25 -> 1("# Part") + 4(header) = 5 -> bodyBudget=20 -> maxBodyLines=19
            const int maxChunkLines = 25;

            // Case A: 旧側 -10,2 をパート1で消費し、パート2は追加行のみ -> -11,0
            var sbA = new System.Text.StringBuilder();
            sbA.AppendLine("# Unstaged changes relative to the index");
            sbA.AppendLine("diff --git a/caseA.txt b/caseA.txt");
            sbA.AppendLine("index 1111111..2222222 100644");
            sbA.AppendLine("--- a/caseA.txt");
            sbA.AppendLine("+++ b/caseA.txt");
            sbA.AppendLine("@@ -10,2 +20,25 @@");
            sbA.AppendLine("-old1");
            sbA.AppendLine("-old2");
            for (var i = 1; i <= 25; i++) { sbA.AppendLine($"+add{i}"); }
            var prepA = await CursorReviewDiffPreparer.PrepareAsync(Path.Combine(tempDir, "a"), "A", sbA.ToString().Replace("\r\n", "\n"), ["caseA.txt"], maxChunkLines);
            var part2A = await File.ReadAllLinesAsync(prepA.Chunks[1].FullPath);
            Assert.Contains(part2A, l => l == "@@ -11,0 +37,8 @@ (continued)");

            // Case B: 元から旧側が空 (-5,0) -> 継続も -5,0 のまま維持
            var sbB = new System.Text.StringBuilder();
            sbB.AppendLine("# Unstaged changes relative to the index");
            sbB.AppendLine("diff --git a/caseB.txt b/caseB.txt");
            sbB.AppendLine("index 1111111..2222222 100644");
            sbB.AppendLine("--- a/caseB.txt");
            sbB.AppendLine("+++ b/caseB.txt");
            sbB.AppendLine("@@ -5,0 +6,25 @@");
            for (var i = 1; i <= 25; i++) { sbB.AppendLine($"+add{i}"); }
            var prepB = await CursorReviewDiffPreparer.PrepareAsync(Path.Combine(tempDir, "b"), "B", sbB.ToString().Replace("\r\n", "\n"), ["caseB.txt"], maxChunkLines);
            var part2B = await File.ReadAllLinesAsync(prepB.Chunks[1].FullPath);
            Assert.Contains(part2B, l => l == "@@ -5,0 +25,6 @@ (continued)");

            // Case C: 新側 +20,2 をパート1で消費し、パート2は削除行のみ -> +21,0
            var sbC = new System.Text.StringBuilder();
            sbC.AppendLine("# Unstaged changes relative to the index");
            sbC.AppendLine("diff --git a/caseC.txt b/caseC.txt");
            sbC.AppendLine("index 1111111..2222222 100644");
            sbC.AppendLine("--- a/caseC.txt");
            sbC.AppendLine("+++ b/caseC.txt");
            sbC.AppendLine("@@ -10,25 +20,2 @@");
            sbC.AppendLine("+new1");
            sbC.AppendLine("+new2");
            for (var i = 1; i <= 25; i++) { sbC.AppendLine($"-del{i}"); }
            var prepC = await CursorReviewDiffPreparer.PrepareAsync(Path.Combine(tempDir, "c"), "C", sbC.ToString().Replace("\r\n", "\n"), ["caseC.txt"], maxChunkLines);
            var part2C = await File.ReadAllLinesAsync(prepC.Chunks[1].FullPath);
            Assert.Contains(part2C, l => l == "@@ -27,8 +21,0 @@ (continued)");
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_SplitsSubmoduleEntryFollowingNormalFileDiff()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-subafter-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            AppendSyntheticDiffEntry(sb, "src/first.cs", 820);
            sb.AppendLine("Submodule libs/trailing 1111111..2222222:");
            sb.AppendLine("  > Trailing submodule update");

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "submodule after normal diff",
                sb.ToString().Replace("\r\n", "\n"),
                ["src/first.cs", "libs/trailing"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.Contains(prepared.Chunks, c => c.IncludedPaths.Contains("libs/trailing"));
            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("`libs/trailing`", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_DoesNotDuplicateLongSubmoduleLogBodyAcrossChunks()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-subdup-{Guid.NewGuid():N}");
        try
        {
            const int maxChunkLines = 30;
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("Submodule libs/longlog 1111111..2222222:");
            for (var i = 1; i <= 50; i++)
            {
                sb.AppendLine($"  > commit message {i}");
            }

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "long submodule log context",
                sb.ToString().Replace("\r\n", "\n"),
                ["libs/longlog"],
                maxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.True(prepared.Chunks.Count >= 2);
            var allChunkText = string.Join('\n', await Task.WhenAll(prepared.Chunks.Select(c => File.ReadAllTextAsync(c.FullPath))));
            for (var i = 1; i <= 50; i++)
            {
                var target = $"  > commit message {i}";
                var occurrences = allChunkText.Split('\n').Count(line => line == target);
                Assert.Equal(1, occurrences);
            }
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_KeepsNoNewlineMarkerWithPrecedingLineAcrossSplit()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-nonl-{Guid.NewGuid():N}");
        try
        {
            // maxChunkLines=25 -> 1("# Part") + 4(header) = 5 -> bodyBudget=20 -> maxBodyLines=19
            const int maxChunkLines = 25;
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("diff --git a/nonl.txt b/nonl.txt");
            sb.AppendLine("index 1111111..2222222 100644");
            sb.AppendLine("--- a/nonl.txt");
            sb.AppendLine("+++ b/nonl.txt");
            sb.AppendLine("@@ -1,19 +1,22 @@");
            for (var i = 1; i <= 18; i++)
            {
                sb.AppendLine($" ctx-{i}");
            }
            // 19 行目が "-old-no-nl"、20 行目が "\ No newline at end of file" -> 境界に来る
            sb.AppendLine("-old-no-nl");
            sb.AppendLine("\\ No newline at end of file");
            sb.AppendLine("+new-line-1");
            sb.AppendLine("+new-line-2");
            sb.AppendLine("+new-line-3");
            sb.AppendLine("+new-line-4");

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "no newline marker boundary",
                sb.ToString().Replace("\r\n", "\n"),
                ["nonl.txt"],
                maxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.Equal(2, prepared.Chunks.Count);

            var part1Lines = await File.ReadAllLinesAsync(prepared.Chunks[0].FullPath);
            var part2Lines = await File.ReadAllLinesAsync(prepared.Chunks[1].FullPath);
            Assert.True(part1Lines.Length <= maxChunkLines);
            Assert.True(part2Lines.Length <= maxChunkLines);

            Assert.DoesNotContain("-old-no-nl", part1Lines);
            Assert.DoesNotContain("\\ No newline at end of file", part1Lines);

            var targetIndex = Array.IndexOf(part2Lines, "-old-no-nl");
            Assert.True(targetIndex >= 0, "Expected -old-no-nl in part-02");
            Assert.Equal("\\ No newline at end of file", part2Lines[targetIndex + 1]);
            // 継続ヘッダーの旧側開始行は ctx-1..18 を消費した直後の 19 になる
            Assert.Contains(part2Lines, l => l == "@@ -19,1 +19,4 @@ (continued)");
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_AddsAccurateContinuationHeadersForOversizedCombinedHunk()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-combcont-{Guid.NewGuid():N}");
        try
        {
            // maxChunkLines=25 -> 1("# Part") + 4(header) = 5 -> bodyBudget=20 -> maxBodyLines=19
            const int maxChunkLines = 25;
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("diff --cc conflict.cs");
            sb.AppendLine("index 1111111,2222222..0000000");
            sb.AppendLine("--- a/conflict.cs");
            sb.AppendLine("+++ b/conflict.cs");
            sb.AppendLine("@@@ -10,12 -20,10 +30,25 @@@");
            // part 1 (19 lines): p1=10+10+2+1=23, p2=20+10+1+1=32, res=30+10+4+2+1=47
            for (var i = 1; i <= 10; i++) { sb.AppendLine($"  common-{i}"); }
            for (var i = 1; i <= 4; i++) { sb.AppendLine($"++added-{i}"); }
            sb.AppendLine(" +from_p1_1");
            sb.AppendLine(" +from_p1_2");
            sb.AppendLine("+ from_p2_1");
            sb.AppendLine("- removed_p1");
            sb.AppendLine(" -removed_p2");
            // part 2 (3 lines): p1=3, p2=3, res=2
            sb.AppendLine("--removed_both");
            sb.AppendLine("  end1");
            sb.AppendLine("  end2");

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "combined continuation context",
                sb.ToString().Replace("\r\n", "\n"),
                ["conflict.cs"],
                maxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.Equal(2, prepared.Chunks.Count);

            var part1Lines = await File.ReadAllLinesAsync(prepared.Chunks[0].FullPath);
            var part2Lines = await File.ReadAllLinesAsync(prepared.Chunks[1].FullPath);
            Assert.True(part1Lines.Length <= maxChunkLines);
            Assert.True(part2Lines.Length <= maxChunkLines);

            Assert.Contains(part2Lines, l => l == "@@@ -23,3 -32,3 +47,2 @@@ (continued)");
            Assert.Equal(7, prepared.Chunks[0].AddedLines);
            Assert.Equal(2, prepared.Chunks[0].RemovedLines);
            Assert.Equal(0, prepared.Chunks[1].AddedLines);
            Assert.Equal(1, prepared.Chunks[1].RemovedLines);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    [Fact]
    public async Task CursorReviewDiffPreparer_ExtractsSubmodulePathContainingSpaces()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"ai-runner-prep-subspace-{Guid.NewGuid():N}");
        try
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("# Unstaged changes relative to the index");
            sb.AppendLine("Submodule libs/vendor sdk 1111111..2222222:");
            sb.AppendLine("  > Bump vendor sdk");
            sb.AppendLine("Submodule libs/my module contains modified content");
            AppendSyntheticDiffEntry(sb, "src/normal.cs", 820);

            var prepared = await CursorReviewDiffPreparer.PrepareAsync(
                tempDir,
                "submodule spaces context",
                sb.ToString().Replace("\r\n", "\n"),
                ["libs/vendor sdk", "libs/my module", "src/normal.cs"],
                CursorReviewDiffPreparer.DefaultMaxChunkLines);

            Assert.True(prepared.IsSplit);
            Assert.Contains(prepared.Chunks, c => c.IncludedPaths.Contains("libs/vendor sdk"));
            Assert.Contains(prepared.Chunks, c => c.IncludedPaths.Contains("libs/my module"));

            var index = await File.ReadAllTextAsync(prepared.IndexPath);
            Assert.Contains("| `libs/vendor sdk`", index);
            Assert.Contains("`libs/my module`", index);
        }
        finally
        {
            if (Directory.Exists(tempDir)) { Directory.Delete(tempDir, recursive: true); }
        }
    }

    private static void AppendSyntheticDiffEntry(System.Text.StringBuilder sb, string path, int addedLineCount)
    {
        sb.AppendLine($"diff --git a/{path} b/{path}");
        sb.AppendLine("index 1111111..2222222 100644");
        sb.AppendLine($"--- a/{path}");
        sb.AppendLine($"+++ b/{path}");
        sb.AppendLine($"@@ -0,0 +1,{addedLineCount} @@");
        for (var i = 1; i <= addedLineCount; i++)
        {
            sb.AppendLine($"+// {path} line {i}");
        }
    }
}
