using System.Text;
using System.Text.RegularExpressions;

namespace AiRunner.Cli;

/// <summary>差分テキストから抽出した1ファイル分の変更エントリです。</summary>
internal sealed record CursorDiffEntry(
    string Section,
    string Path,
    IReadOnlyList<string> Lines,
    int AddedLines,
    int RemovedLines,
    int StartLineInFullDiff,
    int EndLineInFullDiff);

/// <summary>Cursor の1回読取上限に収まるように分割した差分チャンク情報です。</summary>
internal sealed record CursorDiffChunk(
    string RelativePath,
    string FullPath,
    int LineCount,
    IReadOnlyList<string> IncludedPaths,
    int AddedLines,
    int RemovedLines);

/// <summary>Cursor レビュー用に一時ディレクトリへ準備したファイル一式です。</summary>
internal sealed record CursorPreparedReviewFiles(
    string ContextPath,
    string DiffPath,
    string IndexPath,
    string? DiffsDirectory,
    IReadOnlyList<CursorDiffChunk> Chunks,
    IReadOnlyList<string> TargetPaths,
    int TotalLines,
    int MaxChunkLines,
    bool IsSplit,
    IReadOnlyList<string>? IndexContinuationPaths = null)
{
    /// <summary>review-index.md が上限を超えた際に生成される継続インデックスの相対パス一覧です。</summary>
    public IReadOnlyList<string> ContinuationIndexPaths { get; init; } = IndexContinuationPaths ?? [];
}

/// <summary>Cursor レビュー向けに目次（review-index.md）と必要時の分割差分ファイル（diffs/part-XX.diff）を生成します。</summary>
internal static class CursorReviewDiffPreparer
{
    /// <summary>Cursor CLI の Read ツール上限（1,000行）に対して余裕を持たせた既定チャンク上限です。</summary>
    internal const int DefaultMaxChunkLines = 800;

    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);

    private static readonly Regex UnifiedHunkHeaderRegex = new(
        @"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$",
        RegexOptions.Compiled);

    private static readonly Regex CombinedMinusRangeRegex = new(
        @"^-(\d+)(?:,(\d+))?$",
        RegexOptions.Compiled);

    private static readonly Regex CombinedPlusRangeRegex = new(
        @"^\+(\d+)(?:,(\d+))?$",
        RegexOptions.Compiled);

    private static readonly Regex SubmoduleRangeSuffixRegex = new(
        @"\s+[0-9a-fA-F]{4,40}\.{2,3}[0-9a-fA-F]{4,40}(?:\s+\([^)]*\))?:?\s*$",
        RegexOptions.Compiled);

    private static readonly Regex SubmoduleStatusSuffixRegex = new(
        @"(?:\s+contains\s+(?:untracked|modified)\s+content|\s+\([^)]*\):?)\s*$",
        RegexOptions.Compiled);

    private static readonly HashSet<string> SectionHeaders = new(StringComparer.Ordinal)
    {
        "# Staged changes",
        "# Unstaged changes relative to the index",
        "# Untracked file"
    };

    /// <summary>
    /// review-context.md / review.diff / review-index.md を書き込み、
    /// 行数が <paramref name="maxChunkLines"/> を超える場合は diffs/part-XX.diff に分割します。
    /// review-index.md 自体が <paramref name="maxChunkLines"/> を超える場合も review-index-XX.md に分割します。
    /// </summary>
    internal static async Task<CursorPreparedReviewFiles> PrepareAsync(
        string tempDir,
        string context,
        string diff,
        IReadOnlyList<string> targetPaths,
        int maxChunkLines = DefaultMaxChunkLines)
    {
        if (maxChunkLines < 20)
        {
            throw new ArgumentOutOfRangeException(nameof(maxChunkLines), "チャンク上限行数は20以上である必要があります。");
        }

        Directory.CreateDirectory(tempDir);

        var contextPath = Path.Combine(tempDir, "review-context.md");
        var diffPath = Path.Combine(tempDir, "review.diff");
        var indexPath = Path.Combine(tempDir, "review-index.md");

        await File.WriteAllTextAsync(contextPath, context, Utf8NoBom).ConfigureAwait(false);
        await File.WriteAllTextAsync(diffPath, diff, Utf8NoBom).ConfigureAwait(false);

        var allLines = SplitLines(diff);
        var entries = ParseEntries(allLines, targetPaths);
        var effectiveTargetPaths = BuildEffectiveTargetPaths(targetPaths, entries);

        string? diffsDirectory = null;
        var chunks = new List<CursorDiffChunk>();
        var isSplit = allLines.Count > maxChunkLines;

        if (isSplit)
        {
            diffsDirectory = Path.Combine(tempDir, "diffs");
            Directory.CreateDirectory(diffsDirectory);
            var chunkDrafts = BuildChunks(entries, maxChunkLines);
            var padWidth = Math.Max(2, chunkDrafts.Count.ToString().Length);

            for (var i = 0; i < chunkDrafts.Count; i++)
            {
                var draft = chunkDrafts[i];
                var fileName = $"part-{(i + 1).ToString().PadLeft(padWidth, '0')}.diff";
                var relativePath = $"diffs/{fileName}";
                var fullPath = Path.Combine(diffsDirectory, fileName);
                var content = string.Join('\n', draft.Lines) + "\n";
                await File.WriteAllTextAsync(fullPath, content, Utf8NoBom).ConfigureAwait(false);

                chunks.Add(new CursorDiffChunk(
                    relativePath,
                    fullPath,
                    draft.Lines.Count,
                    draft.IncludedPaths,
                    draft.AddedLines,
                    draft.RemovedLines));
            }
        }

        var indexFiles = BuildIndexFiles(
            entries,
            chunks,
            effectiveTargetPaths,
            allLines.Count,
            maxChunkLines,
            isSplit);

        var continuationPaths = new List<string>();
        await File.WriteAllTextAsync(indexPath, indexFiles[0].Content, Utf8NoBom).ConfigureAwait(false);
        for (var i = 1; i < indexFiles.Count; i++)
        {
            var continuationName = indexFiles[i].FileName;
            continuationPaths.Add(continuationName);
            await File.WriteAllTextAsync(Path.Combine(tempDir, continuationName), indexFiles[i].Content, Utf8NoBom).ConfigureAwait(false);
        }

        return new CursorPreparedReviewFiles(
            contextPath,
            diffPath,
            indexPath,
            diffsDirectory,
            chunks,
            effectiveTargetPaths,
            allLines.Count,
            maxChunkLines,
            isSplit,
            continuationPaths);
    }

    /// <summary>Git の C 引用形式（例: "b/\346\227\245\346\234\254\350\252\236.txt"）を UTF-8 文字列へ復号します。</summary>
    internal static string UnescapeGitQuotedPath(string raw)
    {
        var trimmed = raw.Trim();
        if (trimmed.Length < 2 || trimmed[0] != '"' || trimmed[^1] != '"')
        {
            return trimmed;
        }

        var inner = trimmed[1..^1];
        var bytes = new List<byte>(inner.Length);
        for (var i = 0; i < inner.Length; i++)
        {
            var ch = inner[i];
            if (ch == '\\' && i + 1 < inner.Length)
            {
                var next = inner[i + 1];
                if (IsOctalDigit(next) && i + 3 < inner.Length && IsOctalDigit(inner[i + 2]) && IsOctalDigit(inner[i + 3]))
                {
                    var octalValue = ((next - '0') << 6) | ((inner[i + 2] - '0') << 3) | (inner[i + 3] - '0');
                    bytes.Add((byte)octalValue);
                    i += 3;
                    continue;
                }

                byte? escaped = next switch
                {
                    'a' => (byte)'\a',
                    'b' => (byte)'\b',
                    'f' => (byte)'\f',
                    'n' => (byte)'\n',
                    'r' => (byte)'\r',
                    't' => (byte)'\t',
                    'v' => (byte)'\v',
                    '\\' => (byte)'\\',
                    '"' => (byte)'"',
                    _ => null
                };
                if (escaped.HasValue)
                {
                    bytes.Add(escaped.Value);
                    i++;
                    continue;
                }
            }

            if (ch <= 0x7F)
            {
                bytes.Add((byte)ch);
            }
            else
            {
                bytes.AddRange(Encoding.UTF8.GetBytes(new[] { ch }));
            }
        }

        return Encoding.UTF8.GetString(bytes.ToArray());
    }

    private static bool IsOctalDigit(char ch) => ch is >= '0' and <= '7';

    private static string StripTrailingCarriageReturn(string line) =>
        line.EndsWith('\r') ? line[..^1] : line;

    private static string SanitizeSingleLineDisplay(string text) =>
        text
            .Replace("\r", "\\r", StringComparison.Ordinal)
            .Replace("\n", "\\n", StringComparison.Ordinal)
            .Replace("\u0085", "\\u0085", StringComparison.Ordinal)
            .Replace("\u2028", "\\u2028", StringComparison.Ordinal)
            .Replace("\u2029", "\\u2029", StringComparison.Ordinal);

    private static bool IsDiffEntryStart(string line) =>
        line.StartsWith("diff --git ", StringComparison.Ordinal)
        || line.StartsWith("diff --cc ", StringComparison.Ordinal)
        || line.StartsWith("diff --combined ", StringComparison.Ordinal);

    private static bool IsHunkHeader(string line)
    {
        var normalized = StripTrailingCarriageReturn(line);
        return normalized.StartsWith("@@ ", StringComparison.Ordinal)
            || TryGetCombinedPrefixWidth(normalized) > 0;
    }

    private static int TryGetCombinedPrefixWidth(string line)
    {
        var normalized = StripTrailingCarriageReturn(line);
        if (!normalized.StartsWith("@@@", StringComparison.Ordinal))
        {
            return 0;
        }

        var count = 0;
        while (count < normalized.Length && normalized[count] == '@')
        {
            count++;
        }

        return count < normalized.Length && normalized[count] == ' ' ? count - 1 : 0;
    }

    private static List<string> SplitLines(string text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return [];
        }

        // ハンク本文の CRLF -> LF 差分を保持するため、行末の '\r' は取り除かない。
        var rawLines = text.Split('\n');
        var count = rawLines.Length;
        if (count > 0 && rawLines[count - 1].Length == 0)
        {
            count--;
        }

        var result = new List<string>(count);
        for (var i = 0; i < count; i++)
        {
            result.Add(rawLines[i]);
        }

        return result;
    }

    private static List<CursorDiffEntry> ParseEntries(
        IReadOnlyList<string> allLines,
        IReadOnlyList<string> fallbackTargetPaths)
    {
        var entries = new List<CursorDiffEntry>();
        var currentSection = "Changes";
        var currentLines = new List<string>();
        var currentStartLine = 0;

        void FlushEntry(int endLine)
        {
            if (currentLines.Count == 0)
            {
                return;
            }

            var path = ExtractEntryPath(currentLines);
            var (added, removed) = CountChanges(currentLines);
            entries.Add(new CursorDiffEntry(
                currentSection,
                path,
                currentLines.ToArray(),
                added,
                removed,
                currentStartLine,
                endLine));
            currentLines.Clear();
        }

        for (var i = 0; i < allLines.Count; i++)
        {
            var line = allLines[i];
            var normalized = StripTrailingCarriageReturn(line);
            var lineNumber = i + 1;

            if (SectionHeaders.Contains(normalized))
            {
                if (currentLines.Count > 0)
                {
                    FlushEntry(lineNumber - 1);
                }

                currentSection = normalized[2..].Trim();
                continue;
            }

            if (IsDiffEntryStart(normalized))
            {
                if (currentLines.Count > 0)
                {
                    FlushEntry(lineNumber - 1);
                }

                currentStartLine = lineNumber;
                currentLines.Add(line);
                continue;
            }

            if (currentLines.Count > 0)
            {
                // Git ハンク本文の行は必ずプレフィックス文字で始まるため、行頭の "Submodule " は常に新しいサブモジュール変更の開始。
                if (normalized.StartsWith("Submodule ", StringComparison.Ordinal))
                {
                    FlushEntry(lineNumber - 1);
                    currentStartLine = lineNumber;
                }

                currentLines.Add(line);
                continue;
            }

            // 最初の diff ヘッダーより前にある変更（diff.submodule=log 等）も元の順序で保持する。
            if (normalized.Length > 0)
            {
                currentStartLine = lineNumber;
                currentLines.Add(line);
            }
        }

        if (currentLines.Count > 0)
        {
            FlushEntry(allLines.Count);
        }

        if (entries.Count == 0 && allLines.Count > 0)
        {
            var fallbackPath = fallbackTargetPaths.FirstOrDefault(p => !string.IsNullOrWhiteSpace(p)) ?? "(diff)";
            var (added, removed) = CountChanges(allLines);
            entries.Add(new CursorDiffEntry(
                "Changes",
                fallbackPath,
                allLines.ToArray(),
                added,
                removed,
                1,
                allLines.Count));
        }

        return entries;
    }

    private static string ExtractEntryPath(IReadOnlyList<string> lines)
    {
        var headerEnd = lines.Count;
        for (var i = 0; i < lines.Count; i++)
        {
            if (IsHunkHeader(lines[i]))
            {
                headerEnd = i;
                break;
            }
        }

        string? plusPath = null;
        string? minusPath = null;
        string? renameToPath = null;
        string? diffHeaderLine = null;

        for (var i = 0; i < headerEnd; i++)
        {
            var line = StripTrailingCarriageReturn(lines[i]);
            if (diffHeaderLine is null && IsDiffEntryStart(line))
            {
                diffHeaderLine = line;
            }
            else if (line.StartsWith("+++ ", StringComparison.Ordinal))
            {
                plusPath = line[4..].Trim();
            }
            else if (line.StartsWith("--- ", StringComparison.Ordinal))
            {
                minusPath = line[4..].Trim();
            }
            else if (line.StartsWith("rename to ", StringComparison.Ordinal))
            {
                renameToPath = UnescapeGitQuotedPath(line["rename to ".Length..]);
            }
        }

        if (!string.IsNullOrWhiteSpace(plusPath) && !string.Equals(plusPath, "/dev/null", StringComparison.Ordinal))
        {
            return StripDiffPrefix(plusPath, "b/");
        }

        if (!string.IsNullOrWhiteSpace(minusPath) && !string.Equals(minusPath, "/dev/null", StringComparison.Ordinal))
        {
            return StripDiffPrefix(minusPath, "a/");
        }

        if (!string.IsNullOrWhiteSpace(renameToPath))
        {
            return renameToPath;
        }

        if (!string.IsNullOrWhiteSpace(diffHeaderLine))
        {
            return ParseDiffHeaderFallbackPath(diffHeaderLine);
        }

        if (lines.Count > 0)
        {
            var firstNormalized = StripTrailingCarriageReturn(lines[0]);
            if (firstNormalized.StartsWith("Submodule ", StringComparison.Ordinal))
            {
                return ExtractSubmodulePath(firstNormalized);
            }
        }

        return "(preamble)";
    }

    private static string ExtractSubmodulePath(string submoduleLine)
    {
        const string prefix = "Submodule ";
        var rest = submoduleLine.Length > prefix.Length ? submoduleLine[prefix.Length..] : string.Empty;
        var rangeMatch = SubmoduleRangeSuffixRegex.Match(rest);
        var pathPart = rangeMatch.Success
            ? rest[..rangeMatch.Index]
            : SubmoduleStatusSuffixRegex.Replace(rest, string.Empty);

        var decoded = UnescapeGitQuotedPath(pathPart);
        if (!string.IsNullOrWhiteSpace(decoded))
        {
            return decoded;
        }

        var fallback = rest.TrimEnd(':').Trim();
        return string.IsNullOrWhiteSpace(fallback) ? "(preamble)" : fallback;
    }

    private static string StripDiffPrefix(string path, string prefix)
    {
        var decoded = UnescapeGitQuotedPath(path);
        return decoded.StartsWith(prefix, StringComparison.Ordinal) ? decoded[prefix.Length..] : decoded;
    }

    private static string ParseDiffHeaderFallbackPath(string diffHeaderLine)
    {
        if (diffHeaderLine.StartsWith("diff --cc ", StringComparison.Ordinal))
        {
            return UnescapeGitQuotedPath(diffHeaderLine["diff --cc ".Length..]);
        }

        if (diffHeaderLine.StartsWith("diff --combined ", StringComparison.Ordinal))
        {
            return UnescapeGitQuotedPath(diffHeaderLine["diff --combined ".Length..]);
        }

        const string marker = "diff --git ";
        var rest = diffHeaderLine.Length > marker.Length ? diffHeaderLine[marker.Length..] : diffHeaderLine;

        var quotedTokens = ParseTwoGitPathTokens(rest);
        if (quotedTokens is { Right: var rightToken })
        {
            return StripDiffPrefix(rightToken, "b/");
        }

        // 通常の "a/<path> b/<path>" で同一パス長の場合は中央で正確に分割する
        if (rest.StartsWith("a/", StringComparison.Ordinal))
        {
            var splitIndex = rest.IndexOf(" b/", StringComparison.Ordinal);
            while (splitIndex > 2)
            {
                var left = rest[2..splitIndex];
                var right = rest[(splitIndex + 3)..];
                if (string.Equals(left, right, StringComparison.Ordinal))
                {
                    return right;
                }

                splitIndex = rest.IndexOf(" b/", splitIndex + 1, StringComparison.Ordinal);
            }
        }

        var lastB = rest.LastIndexOf(" b/", StringComparison.Ordinal);
        if (lastB >= 0 && lastB + 3 < rest.Length)
        {
            return StripDiffPrefix(rest[(lastB + 3)..], "b/");
        }

        return UnescapeGitQuotedPath(rest);
    }

    private static (string Left, string Right)? ParseTwoGitPathTokens(string rest)
    {
        var trimmed = rest.Trim();
        if (!trimmed.StartsWith('"'))
        {
            return null;
        }

        var i = 1;
        while (i < trimmed.Length)
        {
            if (trimmed[i] == '\\' && i + 1 < trimmed.Length)
            {
                i += 2;
                continue;
            }
            if (trimmed[i] == '"')
            {
                var left = trimmed[..(i + 1)];
                var right = trimmed[(i + 1)..].Trim();
                if (!string.IsNullOrEmpty(right))
                {
                    return (left, right);
                }
                return null;
            }
            i++;
        }

        return null;
    }

    private static (int Added, int Removed) CountChanges(
        IReadOnlyList<string> lines,
        bool startInHunk = false,
        int initialCombinedPrefixWidth = 0)
    {
        var added = 0;
        var removed = 0;
        var inHunk = startInHunk;
        var combinedPrefixWidth = initialCombinedPrefixWidth;

        for (var i = 0; i < lines.Count; i++)
        {
            var line = lines[i];

            var normalized = StripTrailingCarriageReturn(line);
            if (normalized.StartsWith("@@ ", StringComparison.Ordinal))
            {
                inHunk = true;
                combinedPrefixWidth = 0;
                continue;
            }

            var detectedCombinedWidth = TryGetCombinedPrefixWidth(normalized);
            if (detectedCombinedWidth > 0)
            {
                inHunk = true;
                combinedPrefixWidth = detectedCombinedWidth;
                continue;
            }

            if (!inHunk || line.Length == 0 || line[0] == '\\')
            {
                continue;
            }

            if (combinedPrefixWidth > 0)
            {
                var checkLen = Math.Min(combinedPrefixWidth, line.Length);
                var hasPlus = false;
                var hasMinus = false;
                for (var c = 0; c < checkLen; c++)
                {
                    if (line[c] == '+') { hasPlus = true; }
                    else if (line[c] == '-') { hasMinus = true; }
                }

                if (hasPlus) { added++; }
                if (hasMinus) { removed++; }
                continue;
            }

            if (line[0] == '+')
            {
                added++;
            }
            else if (line[0] == '-')
            {
                removed++;
            }
        }

        return (added, removed);
    }

    private static IReadOnlyList<string> BuildEffectiveTargetPaths(
        IReadOnlyList<string> targetPaths,
        IReadOnlyList<CursorDiffEntry> entries)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var result = new List<string>();

        foreach (var path in targetPaths)
        {
            if (!string.IsNullOrWhiteSpace(path) && seen.Add(path))
            {
                result.Add(path);
            }
        }

        if (result.Count > 0)
        {
            return result;
        }

        foreach (var entry in entries)
        {
            if (!string.IsNullOrWhiteSpace(entry.Path) && seen.Add(entry.Path))
            {
                result.Add(entry.Path);
            }
        }

        return result;
    }

    private static List<ChunkDraft> BuildChunks(IReadOnlyList<CursorDiffEntry> entries, int maxChunkLines)
    {
        var chunks = new List<ChunkDraft>();
        var currentLines = new List<string>();
        var currentPaths = new List<string>();
        var currentPathSet = new HashSet<string>(StringComparer.Ordinal);
        string? currentSection = null;
        var currentAdded = 0;
        var currentRemoved = 0;

        void FlushChunk()
        {
            if (currentLines.Count == 0)
            {
                return;
            }

            chunks.Add(new ChunkDraft(
                currentLines.ToArray(),
                currentPaths.ToArray(),
                currentAdded,
                currentRemoved));
            currentLines.Clear();
            currentPaths.Clear();
            currentPathSet.Clear();
            currentSection = null;
            currentAdded = 0;
            currentRemoved = 0;
        }

        foreach (var entry in entries)
        {
            var needsSectionHeader = currentLines.Count == 0 || !string.Equals(currentSection, entry.Section, StringComparison.Ordinal);
            var sectionHeaderLines = needsSectionHeader ? 1 : 0;

            if (currentLines.Count > 0 && currentLines.Count + sectionHeaderLines + entry.Lines.Count <= maxChunkLines)
            {
                if (needsSectionHeader)
                {
                    currentLines.Add($"# Section: {SanitizeSingleLineDisplay(entry.Section)}");
                    currentSection = entry.Section;
                }

                currentLines.AddRange(entry.Lines);
                if (currentPathSet.Add(entry.Path))
                {
                    currentPaths.Add(entry.Path);
                }

                currentAdded += entry.AddedLines;
                currentRemoved += entry.RemovedLines;
                continue;
            }

            if (currentLines.Count == 0 && 1 + entry.Lines.Count <= maxChunkLines)
            {
                currentLines.Add($"# Section: {SanitizeSingleLineDisplay(entry.Section)}");
                currentSection = entry.Section;
                currentLines.AddRange(entry.Lines);
                if (currentPathSet.Add(entry.Path))
                {
                    currentPaths.Add(entry.Path);
                }

                currentAdded += entry.AddedLines;
                currentRemoved += entry.RemovedLines;
                continue;
            }

            FlushChunk();

            if (1 + entry.Lines.Count <= maxChunkLines)
            {
                currentLines.Add($"# Section: {SanitizeSingleLineDisplay(entry.Section)}");
                currentSection = entry.Section;
                currentLines.AddRange(entry.Lines);
                if (currentPathSet.Add(entry.Path))
                {
                    currentPaths.Add(entry.Path);
                }

                currentAdded += entry.AddedLines;
                currentRemoved += entry.RemovedLines;
                continue;
            }

            var splitParts = SplitOversizedEntry(entry, maxChunkLines);
            chunks.AddRange(splitParts);
        }

        FlushChunk();
        return chunks;
    }

    private static List<ChunkDraft> SplitOversizedEntry(CursorDiffEntry entry, int maxChunkLines)
    {
        var headerEnd = -1;
        var entryCombinedWidth = 0;
        for (var i = 0; i < entry.Lines.Count; i++)
        {
            if (IsHunkHeader(entry.Lines[i]))
            {
                headerEnd = i;
                entryCombinedWidth = TryGetCombinedPrefixWidth(entry.Lines[i]);
                break;
            }
        }

        if (headerEnd < 0)
        {
            headerEnd = DetectHeaderEndWithoutHunk(entry.Lines);
        }

        // 極端に長いヘッダーがある場合はボディへ回してパートごとの上限超過を防ぐ
        var maxHeaderLines = Math.Max(1, (maxChunkLines / 2) - 1);
        if (headerEnd > maxHeaderLines)
        {
            headerEnd = maxHeaderLines;
        }

        var headerLines = entry.Lines.Take(headerEnd).ToArray();
        var bodyLines = entry.Lines.Skip(headerEnd).ToArray();

        // 1行目の "# Part k/m ..." とヘッダー行を確保した残りがボディ予算
        var bodyBudget = Math.Max(2, maxChunkLines - 1 - headerLines.Length);
        var hunks = SplitBodyIntoHunks(bodyLines);
        var bodyGroups = new List<(List<string> Lines, int CombinedPrefixWidth)>();
        var currentBody = new List<string>();
        var currentCombinedWidth = entryCombinedWidth;

        foreach (var hunk in hunks)
        {
            var hunkCombinedWidth = hunk.Count > 0 ? TryGetCombinedPrefixWidth(hunk[0]) : 0;
            if (hunk.Count <= bodyBudget)
            {
                if (currentBody.Count > 0 && currentBody.Count + hunk.Count > bodyBudget)
                {
                    bodyGroups.Add((currentBody, currentCombinedWidth));
                    currentBody = [];
                }

                if (currentBody.Count == 0)
                {
                    currentCombinedWidth = hunkCombinedWidth;
                }

                currentBody.AddRange(hunk);
                continue;
            }

            if (currentBody.Count > 0)
            {
                bodyGroups.Add((currentBody, currentCombinedWidth));
                currentBody = [];
            }

            var slicedParts = SliceOversizedHunkWithContinuationHeaders(hunk, bodyBudget, hunkCombinedWidth);
            foreach (var part in slicedParts)
            {
                bodyGroups.Add((part, hunkCombinedWidth));
            }
        }

        if (currentBody.Count > 0)
        {
            bodyGroups.Add((currentBody, currentCombinedWidth));
        }

        if (bodyGroups.Count == 0)
        {
            bodyGroups.Add(([], entryCombinedWidth));
        }

        var totalParts = bodyGroups.Count;
        var results = new List<ChunkDraft>(totalParts);
        for (var i = 0; i < totalParts; i++)
        {
            var (groupLines, groupCombinedWidth) = bodyGroups[i];
            var partLines = new List<string>(1 + headerLines.Length + groupLines.Count)
            {
                $"# Part {i + 1}/{totalParts} of {SanitizeSingleLineDisplay(entry.Path)} ({SanitizeSingleLineDisplay(entry.Section)})"
            };
            partLines.AddRange(headerLines);
            partLines.AddRange(groupLines);

            var bodyCounts = CountChanges(groupLines, startInHunk: true, initialCombinedPrefixWidth: groupCombinedWidth);
            results.Add(new ChunkDraft(partLines, [entry.Path], bodyCounts.Added, bodyCounts.Removed));
        }

        return results;
    }

    private static int DetectHeaderEndWithoutHunk(IReadOnlyList<string> lines)
    {
        if (lines.Count == 0)
        {
            return 0;
        }

        var first = StripTrailingCarriageReturn(lines[0]);
        if (first.StartsWith("Submodule ", StringComparison.Ordinal))
        {
            // サブモジュール変更は先頭の要約行だけを再掲し、コミットログ本文は重複させない。
            return 1;
        }

        if (!IsDiffEntryStart(first))
        {
            return 0;
        }

        var end = 1;
        for (var i = 1; i < lines.Count; i++)
        {
            var line = StripTrailingCarriageReturn(lines[i]);
            if (IsDiffMetadataLine(line))
            {
                end = i + 1;
                continue;
            }

            break;
        }

        return end;
    }

    private static bool IsDiffMetadataLine(string line) =>
        line.StartsWith("index ", StringComparison.Ordinal)
        || line.StartsWith("old mode ", StringComparison.Ordinal)
        || line.StartsWith("new mode ", StringComparison.Ordinal)
        || line.StartsWith("deleted file mode ", StringComparison.Ordinal)
        || line.StartsWith("new file mode ", StringComparison.Ordinal)
        || line.StartsWith("copy from ", StringComparison.Ordinal)
        || line.StartsWith("copy to ", StringComparison.Ordinal)
        || line.StartsWith("rename from ", StringComparison.Ordinal)
        || line.StartsWith("rename to ", StringComparison.Ordinal)
        || line.StartsWith("similarity index ", StringComparison.Ordinal)
        || line.StartsWith("dissimilarity index ", StringComparison.Ordinal)
        || line.StartsWith("Binary files ", StringComparison.Ordinal)
        || line.StartsWith("GIT binary patch", StringComparison.Ordinal)
        || line.StartsWith("--- ", StringComparison.Ordinal)
        || line.StartsWith("+++ ", StringComparison.Ordinal);

    private static List<List<string>> SliceOversizedHunkWithContinuationHeaders(
        List<string> hunk,
        int bodyBudget,
        int combinedPrefixWidth)
    {
        var slices = new List<List<string>>();
        if (hunk.Count == 0)
        {
            return slices;
        }

        var firstHeaderMatch = UnifiedHunkHeaderRegex.Match(StripTrailingCarriageReturn(hunk[0]));
        if (firstHeaderMatch.Success)
        {
            var oldLine = int.Parse(firstHeaderMatch.Groups[1].Value);
            var origOldCount = firstHeaderMatch.Groups[2].Success ? int.Parse(firstHeaderMatch.Groups[2].Value) : 1;
            var newLine = int.Parse(firstHeaderMatch.Groups[3].Value);
            var origNewCount = firstHeaderMatch.Groups[4].Success ? int.Parse(firstHeaderMatch.Groups[4].Value) : 1;
            var offset = 1;
            var isFirst = true;

            while (offset < hunk.Count)
            {
                var maxBodyLines = Math.Max(1, bodyBudget - 1);
                var count = Math.Min(maxBodyLines, hunk.Count - offset);
                // "\ No newline at end of file" を対象行から切り離さないよう、境界に掛かる場合は直前行ごと次チャンクへ送る。
                while (count > 1 && offset + count < hunk.Count
                    && StripTrailingCarriageReturn(hunk[offset + count]).StartsWith("\\", StringComparison.Ordinal))
                {
                    count--;
                }

                var sliceBody = hunk.GetRange(offset, count);
                var sliceOldStart = oldLine;
                var sliceNewStart = newLine;
                var sliceOldCount = 0;
                var sliceNewCount = 0;

                foreach (var line in sliceBody)
                {
                    if (line.Length == 0 || line == "\r" || line[0] == ' ')
                    {
                        oldLine++;
                        newLine++;
                        sliceOldCount++;
                        sliceNewCount++;
                    }
                    else if (line[0] == '-')
                    {
                        oldLine++;
                        sliceOldCount++;
                    }
                    else if (line[0] == '+')
                    {
                        newLine++;
                        sliceNewCount++;
                    }
                    // '\' (No newline at end of file) は行番号を進めない
                }

                // unified diff の空範囲（count=0）は直前行を指すため、元から空でない側が0行になった場合は開始行を-1補正する。
                var headerOldStart = origOldCount == 0
                    ? oldLine == 0 ? 0 : sliceOldStart
                    : (sliceOldCount == 0 ? Math.Max(0, sliceOldStart - 1) : sliceOldStart);
                var headerNewStart = origNewCount == 0
                    ? newLine == 0 ? 0 : sliceNewStart
                    : (sliceNewCount == 0 ? Math.Max(0, sliceNewStart - 1) : sliceNewStart);

                var header = isFirst
                    ? hunk[0]
                    : $"@@ -{headerOldStart},{sliceOldCount} +{headerNewStart},{sliceNewCount} @@ (continued)";
                var slice = new List<string>(1 + sliceBody.Count) { header };
                slice.AddRange(sliceBody);
                slices.Add(slice);

                offset += count;
                isFirst = false;
            }

            return slices;
        }

        if (combinedPrefixWidth > 0)
        {
            var hasCombinedHeader = TryParseCombinedHunkHeader(
                hunk[0],
                combinedPrefixWidth,
                out var parentStarts,
                out var parentCounts,
                out var resultStart,
                out var resultCount);
            var atPrefix = new string('@', combinedPrefixWidth + 1);
            var curParentLines = hasCombinedHeader ? (int[])parentStarts.Clone() : [];
            var curResLine = resultStart;
            var offset = 1;
            var isFirst = true;
            var fallbackHeader = $"# Continued combined hunk from {SanitizeSingleLineDisplay(StripTrailingCarriageReturn(hunk[0]))}";

            while (offset < hunk.Count)
            {
                var maxBodyLines = Math.Max(1, bodyBudget - 1);
                var count = Math.Min(maxBodyLines, hunk.Count - offset);
                while (count > 1 && offset + count < hunk.Count
                    && StripTrailingCarriageReturn(hunk[offset + count]).StartsWith("\\", StringComparison.Ordinal))
                {
                    count--;
                }

                var sliceBody = hunk.GetRange(offset, count);
                string header;
                if (isFirst)
                {
                    header = hunk[0];
                }
                else if (hasCombinedHeader)
                {
                    header = BuildCombinedContinuationHeader(
                        atPrefix,
                        curParentLines,
                        parentStarts,
                        parentCounts,
                        curResLine,
                        resultStart,
                        resultCount,
                        combinedPrefixWidth,
                        sliceBody);
                }
                else
                {
                    header = fallbackHeader;
                }

                if (hasCombinedHeader)
                {
                    AdvanceCombinedCounters(curParentLines, ref curResLine, combinedPrefixWidth, sliceBody, out _, out _);
                }

                var slice = new List<string>(1 + sliceBody.Count) { header };
                slice.AddRange(sliceBody);
                slices.Add(slice);
                offset += count;
                isFirst = false;
            }

            return slices;
        }

        // ハンク見出しを持たない巨大ブロック（異常系フォールバック）は行境界で分割する
        for (var offset = 0; offset < hunk.Count; offset += bodyBudget)
        {
            var length = Math.Min(bodyBudget, hunk.Count - offset);
            slices.Add(hunk.GetRange(offset, length));
        }

        return slices;
    }

    private static bool TryParseCombinedHunkHeader(
        string headerLine,
        int expectedParents,
        out int[] parentStarts,
        out int[] parentCounts,
        out int resultStart,
        out int resultCount)
    {
        parentStarts = [];
        parentCounts = [];
        resultStart = 0;
        resultCount = 0;

        var normalized = StripTrailingCarriageReturn(headerLine);
        var atPrefix = new string('@', expectedParents + 1);
        var openMarker = atPrefix + " ";
        var closeMarker = " " + atPrefix;
        if (!normalized.StartsWith(openMarker, StringComparison.Ordinal))
        {
            return false;
        }

        var closeIndex = normalized.IndexOf(closeMarker, openMarker.Length, StringComparison.Ordinal);
        if (closeIndex < 0)
        {
            return false;
        }

        var tokens = normalized[openMarker.Length..closeIndex]
            .Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length != expectedParents + 1)
        {
            return false;
        }

        var starts = new int[expectedParents];
        var counts = new int[expectedParents];
        for (var p = 0; p < expectedParents; p++)
        {
            var match = CombinedMinusRangeRegex.Match(tokens[p]);
            if (!match.Success)
            {
                return false;
            }

            starts[p] = int.Parse(match.Groups[1].Value);
            counts[p] = match.Groups[2].Success ? int.Parse(match.Groups[2].Value) : 1;
        }

        var plusMatch = CombinedPlusRangeRegex.Match(tokens[^1]);
        if (!plusMatch.Success)
        {
            return false;
        }

        parentStarts = starts;
        parentCounts = counts;
        resultStart = int.Parse(plusMatch.Groups[1].Value);
        resultCount = plusMatch.Groups[2].Success ? int.Parse(plusMatch.Groups[2].Value) : 1;
        return true;
    }

    private static string BuildCombinedContinuationHeader(
        string atPrefix,
        int[] sliceParentStarts,
        int[] origParentStarts,
        int[] origParentCounts,
        int sliceResStart,
        int origResStart,
        int origResCount,
        int parentCount,
        IReadOnlyList<string> sliceBody)
    {
        var tempParents = (int[])sliceParentStarts.Clone();
        var tempRes = sliceResStart;
        AdvanceCombinedCounters(tempParents, ref tempRes, parentCount, sliceBody, out var sliceParentCounts, out var sliceResCount);

        var ranges = new string[parentCount];
        for (var p = 0; p < parentCount; p++)
        {
            var headerStart = origParentCounts[p] == 0
                ? origParentStarts[p]
                : (sliceParentCounts[p] == 0 ? Math.Max(0, sliceParentStarts[p] - 1) : sliceParentStarts[p]);
            ranges[p] = $"-{headerStart},{sliceParentCounts[p]}";
        }

        var headerRes = origResCount == 0
            ? origResStart
            : (sliceResCount == 0 ? Math.Max(0, sliceResStart - 1) : sliceResStart);
        return $"{atPrefix} {string.Join(' ', ranges)} +{headerRes},{sliceResCount} {atPrefix} (continued)";
    }

    private static void AdvanceCombinedCounters(
        int[] curParentLines,
        ref int curResLine,
        int parentCount,
        IReadOnlyList<string> sliceBody,
        out int[] sliceParentCounts,
        out int sliceResCount)
    {
        sliceParentCounts = new int[parentCount];
        sliceResCount = 0;

        foreach (var line in sliceBody)
        {
            if (line.Length > 0 && line[0] == '\\')
            {
                continue;
            }

            var hasMinus = false;
            for (var p = 0; p < parentCount; p++)
            {
                var ch = p < line.Length && line[p] != '\r' ? line[p] : ' ';
                if (ch == '-')
                {
                    hasMinus = true;
                    break;
                }
            }

            if (hasMinus)
            {
                for (var p = 0; p < parentCount; p++)
                {
                    var ch = p < line.Length && line[p] != '\r' ? line[p] : ' ';
                    if (ch == '-')
                    {
                        curParentLines[p]++;
                        sliceParentCounts[p]++;
                    }
                }
            }
            else
            {
                curResLine++;
                sliceResCount++;
                for (var p = 0; p < parentCount; p++)
                {
                    var ch = p < line.Length && line[p] != '\r' ? line[p] : ' ';
                    if (ch == ' ')
                    {
                        curParentLines[p]++;
                        sliceParentCounts[p]++;
                    }
                }
            }
        }
    }

    private static List<List<string>> SplitBodyIntoHunks(IReadOnlyList<string> bodyLines)
    {
        var hunks = new List<List<string>>();
        var current = new List<string>();

        for (var i = 0; i < bodyLines.Count; i++)
        {
            var line = bodyLines[i];
            if (IsHunkHeader(line) && current.Count > 0)
            {
                hunks.Add(current);
                current = [];
            }

            current.Add(line);
        }

        if (current.Count > 0)
        {
            hunks.Add(current);
        }

        return hunks;
    }

    private static List<(string FileName, string Content)> BuildIndexFiles(
        IReadOnlyList<CursorDiffEntry> entries,
        IReadOnlyList<CursorDiffChunk> chunks,
        IReadOnlyList<string> targetPaths,
        int totalLines,
        int maxChunkLines,
        bool isSplit)
    {
        var headerLines = new List<string>
        {
            "# Review Index",
            string.Empty,
            $"- Changed files: {targetPaths.Count}",
            $"- Total diff lines: {totalLines}",
            $"- Split into chunks: {(isSplit ? $"yes ({chunks.Count} files, each <= {maxChunkLines} lines)" : "no (fits in one Read call)")}",
            string.Empty,
            "## How to read"
        };

        if (isSplit && chunks.Count > 0)
        {
            headerLines.Add($"- Do NOT read the unsplit `review.diff` ({totalLines} lines exceeds the single-read limit).");
            headerLines.Add($"- Read ALL {chunks.Count} chunk file(s) from `{chunks[0].RelativePath}` through `{chunks[^1].RelativePath}` before finishing your review.");
        }
        else if (isSplit)
        {
            headerLines.Add($"- Do NOT read the unsplit `review.diff` ({totalLines} lines exceeds the single-read limit).");
        }
        else
        {
            headerLines.Add("- Read `review.diff` once in full (all lines fit within a single Read call).");
        }

        var detailLines = new List<string>
        {
            string.Empty,
            "## Target files checklist"
        };
        foreach (var path in targetPaths)
        {
            detailLines.Add($"- [ ] `{EscapeInlineCode(path)}`");
        }

        detailLines.Add(string.Empty);
        if (isSplit)
        {
            detailLines.Add("## Split diff chunks");
            detailLines.Add("| Chunk File | Lines | Included Files | +/- |");
            detailLines.Add("| --- | ---: | --- | --- |");
            foreach (var chunk in chunks)
            {
                var filesText = string.Join(", ", chunk.IncludedPaths.Select(p => $"`{EscapeTableCell(p)}`"));
                detailLines.Add($"| `{chunk.RelativePath}` | {chunk.LineCount} | {filesText} | +{chunk.AddedLines} / -{chunk.RemovedLines} |");
            }
        }
        else
        {
            detailLines.Add("## Diff entries in review.diff");
            detailLines.Add("| Section | File | Lines | +/- |");
            detailLines.Add("| --- | --- | --- | --- |");
            foreach (var entry in entries)
            {
                detailLines.Add($"| {EscapeTableCell(entry.Section)} | `{EscapeTableCell(entry.Path)}` | {entry.StartLineInFullDiff}-{entry.EndLineInFullDiff} | +{entry.AddedLines} / -{entry.RemovedLines} |");
            }
        }

        if (headerLines.Count + detailLines.Count <= maxChunkLines)
        {
            var single = new List<string>(headerLines.Count + detailLines.Count);
            single.AddRange(headerLines);
            single.AddRange(detailLines);
            return [("review-index.md", string.Join('\n', single) + "\n")];
        }

        // review-index.md 自体が上限を超える場合は継続ファイルへ分割し、先頭ファイルに範囲案内を置く
        var reservedNoticeLines = 2; // 空行 + 案内1行（または2行）
        var firstDetailBudget = Math.Max(1, maxChunkLines - headerLines.Count - reservedNoticeLines);
        var continuationBudget = Math.Max(1, maxChunkLines - 2); // 先頭見出し + 空行

        var firstDetails = detailLines.Take(firstDetailBudget).ToList();
        var remainingDetails = detailLines.Skip(firstDetailBudget).ToList();

        var continuationChunks = new List<List<string>>();
        for (var offset = 0; offset < remainingDetails.Count; offset += continuationBudget)
        {
            var length = Math.Min(continuationBudget, remainingDetails.Count - offset);
            continuationChunks.Add(remainingDetails.GetRange(offset, length));
        }

        var totalIndexFiles = 1 + continuationChunks.Count;
        var padWidth = Math.Max(2, totalIndexFiles.ToString().Length);
        var continuationNames = Enumerable.Range(2, continuationChunks.Count)
            .Select(n => $"review-index-{n.ToString().PadLeft(padWidth, '0')}.md")
            .ToArray();

        var firstLines = new List<string>(headerLines.Count + reservedNoticeLines + firstDetails.Count);
        firstLines.AddRange(headerLines);
        firstLines.Add($"- Index is split across {totalIndexFiles} files; also read `{continuationNames[0]}` through `{continuationNames[^1]}`.");
        firstLines.Add(string.Empty);
        firstLines.AddRange(firstDetails);

        var result = new List<(string FileName, string Content)>(totalIndexFiles)
        {
            ("review-index.md", string.Join('\n', firstLines) + "\n")
        };

        for (var i = 0; i < continuationChunks.Count; i++)
        {
            var contLines = new List<string>(2 + continuationChunks[i].Count)
            {
                $"# Review Index (Part {i + 2}/{totalIndexFiles})",
                string.Empty
            };
            contLines.AddRange(continuationChunks[i]);
            result.Add((continuationNames[i], string.Join('\n', contLines) + "\n"));
        }

        return result;
    }

    private static string EscapeInlineCode(string text) =>
        SanitizeSingleLineDisplay(text).Replace("`", "\\`", StringComparison.Ordinal);

    private static string EscapeTableCell(string text) =>
        SanitizeSingleLineDisplay(text).Replace("|", "\\|", StringComparison.Ordinal);

    private sealed record ChunkDraft(
        IReadOnlyList<string> Lines,
        IReadOnlyList<string> IncludedPaths,
        int AddedLines,
        int RemovedLines);
}
