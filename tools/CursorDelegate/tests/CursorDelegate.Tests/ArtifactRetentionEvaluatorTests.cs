using System.Text.Json;
using CursorDelegate.Cli;
using Xunit;

namespace CursorDelegate.Tests;

public sealed class ArtifactRetentionEvaluatorTests
{
    [Fact]
    public void NonDelegationArtifact_Expired_IsDeleted()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8);

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.Delete, decision.Action);
    }

    [Fact]
    public void UnresolvedWorktree_Expired_IsPendingReview()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, withWorktree: true);

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.Contains("[Cursor][PENDING_REVIEW]", decision.Message);
    }

    [Fact]
    public void UnresolvedWorktree_Recent_IsPendingReviewWithoutDelete()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 1, withState: true, withWorktree: true);

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.True(Directory.Exists(artifact.Path));
    }

    [Fact]
    public void ResolvedIntegratedWithoutWorktree_Expired_IsDeleted()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, integrationStatus: "Integrated");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.Delete, decision.Action);
    }

    [Fact]
    public void ResolvedAbandonedWithoutWorktree_Expired_IsDeleted()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, integrationStatus: "Abandoned");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.Delete, decision.Action);
    }

    [Fact]
    public void ResolvedIntegratedWithWorktree_Expired_IsRetained()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, withWorktree: true, integrationStatus: "Integrated");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.RetainWithWarning, decision.Action);
        Assert.Contains("[Cursor][CLEANUP_SKIP]", decision.Message);
    }

    [Fact]
    public void ResolvedIntegrationWithUnreadableState_IsPendingReview()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, integrationStatus: "Integrated");
        File.WriteAllText(Path.Combine(artifact.Path, "delegation-repository-state.json"), "{ invalid");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.Contains("unreadable", decision.Message);
    }

    [Fact]
    public void IntegrationResultWithoutRepositoryState_IsPendingReview()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, integrationStatus: "Abandoned");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.Contains("without delegation-repository-state.json", decision.Message);
    }

    [Fact]
    public void MissingRecordedWorktree_IsPendingReviewWithStaleRegistrationHint()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, recordMissingWorktree: true);

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.Contains("Git registration may be stale", decision.Message);
    }

    [Fact]
    public void InvalidRecordedWorktreePath_IsPendingReview()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8);
        WriteRepositoryState(artifact.Path, "\0", "\"Git\"");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
        Assert.Contains("path is invalid", decision.Message);
    }

    [Fact]
    public void ConflictIntegration_Expired_IsPendingReview()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, withWorktree: true, integrationStatus: "Conflict");

        var decision = ArtifactRetentionEvaluator.Evaluate(artifact.Path, CutoffUtc(7));

        Assert.Equal(ArtifactRetentionAction.PendingReview, decision.Action);
    }

    [Fact]
    public void LegacyNumericRepositoryKind_IsReadableForRetention()
    {
        using var artifact = CreateArtifactDirectory(ageDays: 8, withState: true, withWorktree: true, repositoryKindNumeric: 0);

        var lifecycle = ArtifactRetentionEvaluator.ClassifyLifecycle(artifact.Path, out _);

        Assert.Equal(DelegationLifecycleState.Unresolved, lifecycle);
    }

    [Fact]
    public void Maintain_DeletesResolvedArtifactAndRetainsPendingReview()
    {
        var root = Path.Combine(Path.GetTempPath(), "cursor-retention-manager-tests", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var resolved = Path.Combine(root, "resolved");
            Directory.CreateDirectory(resolved);
            WriteRepositoryState(resolved, delegatedWorktree: null, repositoryKindJson: "\"Git\"");
            File.WriteAllText(Path.Combine(resolved, "integration-result.json"), """{"status":"Integrated"}""");
            Directory.SetLastWriteTimeUtc(resolved, DateTime.UtcNow.AddDays(-8));

            var pending = Path.Combine(root, "pending");
            var pendingWorktree = Path.Combine(pending, "worktree");
            Directory.CreateDirectory(pendingWorktree);
            WriteRepositoryState(pending, pendingWorktree, "\"Git\"");
            Directory.SetLastWriteTimeUtc(pending, DateTime.UtcNow.AddDays(-8));
            var messages = new List<string>();

            ArtifactRetentionManager.Maintain(root, messages.Add);

            Assert.False(Directory.Exists(resolved));
            Assert.True(Directory.Exists(pending));
            Assert.Contains(messages, message => message.Contains("[Cursor][PENDING_REVIEW]", StringComparison.Ordinal));
        }
        finally
        {
            if (Directory.Exists(root))
            {
                Directory.Delete(root, recursive: true);
            }
        }
    }

    private static DateTime CutoffUtc(int retentionDays) => DateTime.UtcNow.AddDays(-retentionDays);

    private static TempArtifactDirectory CreateArtifactDirectory(
        int ageDays,
        bool withState = false,
        bool withWorktree = false,
        string? integrationStatus = null,
        int? repositoryKindNumeric = null,
        bool recordMissingWorktree = false)
    {
        var path = Path.Combine(Path.GetTempPath(), "cursor-retention-tests", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(path);
        var worktree = Path.Combine(path, "worktree");
        if (withWorktree)
        {
            Directory.CreateDirectory(worktree);
        }

        if (withState)
        {
            var repositoryKind = repositoryKindNumeric.HasValue
                ? repositoryKindNumeric.Value.ToString()
                : "\"Git\"";
            WriteRepositoryState(
                path,
                withWorktree || recordMissingWorktree ? worktree : null,
                repositoryKind);
        }

        if (!string.IsNullOrWhiteSpace(integrationStatus))
        {
            File.WriteAllText(
                Path.Combine(path, "integration-result.json"),
                $$"""{"status":"{{integrationStatus}}","worktreeRetained":false}""");
        }

        Directory.SetLastWriteTimeUtc(path, DateTime.UtcNow.AddDays(-ageDays));
        return new TempArtifactDirectory(path);
    }

    private static void WriteRepositoryState(
        string artifactPath,
        string? delegatedWorktree,
        string repositoryKindJson)
    {
        var delegatedWorktreeJson = delegatedWorktree is null ? "null" : JsonSerializer.Serialize(delegatedWorktree);
        File.WriteAllText(
            Path.Combine(artifactPath, "delegation-repository-state.json"),
            $$"""
            {
              "RepositoryKind": {{repositoryKindJson}},
              "PrimaryWorkspace": "C:\\primary",
              "EffectiveWorkspace": {{delegatedWorktreeJson}},
              "DelegatedWorktree": {{delegatedWorktreeJson}},
              "IsolationMode": "GitWorktree"
            }
            """);
    }

    private sealed class TempArtifactDirectory : IDisposable
    {
        public TempArtifactDirectory(string path) => Path = path;

        public string Path { get; }

        public void Dispose()
        {
            if (Directory.Exists(Path))
            {
                Directory.Delete(Path, recursive: true);
            }
        }
    }
}
