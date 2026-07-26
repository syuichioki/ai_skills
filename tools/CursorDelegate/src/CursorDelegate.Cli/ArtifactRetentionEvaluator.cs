using System.Text.Json;

namespace CursorDelegate.Cli;

/// <summary>成果物ディレクトリの保持・削除判断です。</summary>
public enum ArtifactRetentionAction
{
    None,
    Delete,
    RetainWithWarning,
    PendingReview
}

/// <summary>単一成果物に対する保持判断です。</summary>
public sealed record ArtifactRetentionDecision(
    ArtifactRetentionAction Action,
    string? Message);

/// <summary>委譲成果物のライフサイクル状態です。</summary>
public enum DelegationLifecycleState
{
    NonDelegation,
    ResolvedIntegrated,
    ResolvedAbandoned,
    Unresolved,
    Inconsistent,
    Unreadable
}

/// <summary>成果物の年齢と委譲状態に基づき、削除可否を判断します。</summary>
public static class ArtifactRetentionEvaluator
{
    public const int RetentionDays = 7;

    /// <summary>成果物ディレクトリの保持判断を返します。</summary>
    public static ArtifactRetentionDecision Evaluate(string artifactDirectory, DateTime cutoffUtc)
    {
        var info = new DirectoryInfo(artifactDirectory);
        if (info.Attributes.HasFlag(FileAttributes.ReparsePoint))
        {
            return new ArtifactRetentionDecision(ArtifactRetentionAction.None, null);
        }

        var lifecycle = ClassifyLifecycle(artifactDirectory, out var lifecycleDetail);
        if (lifecycle is DelegationLifecycleState.Unresolved or DelegationLifecycleState.Inconsistent or DelegationLifecycleState.Unreadable)
        {
            var detail = lifecycleDetail ?? lifecycle.ToString();
            return new ArtifactRetentionDecision(
                ArtifactRetentionAction.PendingReview,
                $"[Cursor][PENDING_REVIEW] {info.Name}: {detail}");
        }

        var isExpired = info.LastWriteTimeUtc < cutoffUtc;
        if (!isExpired)
        {
            return new ArtifactRetentionDecision(ArtifactRetentionAction.None, null);
        }

        if (lifecycle == DelegationLifecycleState.NonDelegation)
        {
            return new ArtifactRetentionDecision(
                ArtifactRetentionAction.Delete,
                $"[Cursor][CLEANUP] 7日を超えた成果物を削除しました: {info.Name}");
        }

        if (lifecycle is DelegationLifecycleState.ResolvedIntegrated or DelegationLifecycleState.ResolvedAbandoned)
        {
            if (IsDelegatedWorktreeAbsent(artifactDirectory))
            {
                return new ArtifactRetentionDecision(
                    ArtifactRetentionAction.Delete,
                    $"[Cursor][CLEANUP] 7日を超えた成果物を削除しました: {info.Name}");
            }

            return new ArtifactRetentionDecision(
                ArtifactRetentionAction.RetainWithWarning,
                $"[Cursor][CLEANUP_SKIP] {info.Name}: 解決済みですが委譲worktreeが残っているため削除しません。");
        }

        return new ArtifactRetentionDecision(
            ArtifactRetentionAction.RetainWithWarning,
            $"[Cursor][CLEANUP_SKIP] {info.Name}: 未解決の委譲成果物のため削除しません。");
    }

    /// <summary>委譲成果物のライフサイクル状態を分類します。</summary>
    public static DelegationLifecycleState ClassifyLifecycle(string artifactDirectory, out string? detail)
    {
        detail = null;
        var statePath = Path.Combine(artifactDirectory, "delegation-repository-state.json");
        var integrationPath = Path.Combine(artifactDirectory, "integration-result.json");
        var expectedWorktree = Path.GetFullPath(Path.Combine(artifactDirectory, "worktree"));
        var hasState = File.Exists(statePath);
        var hasWorktree = Directory.Exists(expectedWorktree);
        var hasIntegrationResult = File.Exists(integrationPath);

        if (!hasState && !hasWorktree && !hasIntegrationResult)
        {
            return DelegationLifecycleState.NonDelegation;
        }

        string? integrationStatus = null;
        if (hasIntegrationResult)
        {
            if (!TryReadIntegrationStatus(integrationPath, out integrationStatus, out var readError))
            {
                detail = readError;
                return DelegationLifecycleState.Unreadable;
            }
        }

        if (!hasState)
        {
            detail = hasWorktree
                ? "worktree exists without delegation-repository-state.json"
                : "integration result exists without delegation-repository-state.json";
            return DelegationLifecycleState.Inconsistent;
        }

        if (!TryReadRepositoryState(statePath, out var repositoryKind, out var delegatedWorktree, out var stateError))
        {
            detail = stateError;
            return DelegationLifecycleState.Unreadable;
        }

        if (!string.IsNullOrWhiteSpace(delegatedWorktree))
        {
            string normalizedDelegated;
            try
            {
                normalizedDelegated = Path.GetFullPath(delegatedWorktree);
            }
            catch (Exception exception)
            {
                detail = $"delegated worktree path is invalid: {exception.Message}";
                return DelegationLifecycleState.Unreadable;
            }

            if (!normalizedDelegated.Equals(expectedWorktree, StringComparison.OrdinalIgnoreCase))
            {
                detail = $"delegated worktree path does not match artifact-owned worktree ({normalizedDelegated})";
                return DelegationLifecycleState.Inconsistent;
            }
        }

        if (integrationStatus is "Integrated")
        {
            detail = integrationStatus;
            return DelegationLifecycleState.ResolvedIntegrated;
        }

        if (integrationStatus is "Abandoned")
        {
            detail = integrationStatus;
            return DelegationLifecycleState.ResolvedAbandoned;
        }

        if (integrationStatus is "Conflict")
        {
            detail = "integration status is Conflict";
            return DelegationLifecycleState.Unresolved;
        }

        if (repositoryKind == DelegationRepositoryKind.Git && hasWorktree && string.IsNullOrWhiteSpace(delegatedWorktree))
        {
            detail = "artifact worktree exists but delegation state has no delegatedWorktree";
            return DelegationLifecycleState.Inconsistent;
        }

        if (!string.IsNullOrWhiteSpace(delegatedWorktree) && !hasWorktree)
        {
            detail = "recorded delegated worktree path is missing; Git registration may be stale";
            return DelegationLifecycleState.Unresolved;
        }

        detail = integrationStatus is null ? "integration result is missing" : $"integration status is {integrationStatus}";
        return DelegationLifecycleState.Unresolved;
    }

    private static bool IsDelegatedWorktreeAbsent(string artifactDirectory)
    {
        var statePath = Path.Combine(artifactDirectory, "delegation-repository-state.json");
        if (File.Exists(statePath)
            && TryReadRepositoryState(statePath, out _, out var delegatedWorktree, out _)
            && !string.IsNullOrWhiteSpace(delegatedWorktree))
        {
            return !Directory.Exists(delegatedWorktree);
        }

        return !Directory.Exists(Path.Combine(artifactDirectory, "worktree"));
    }

    private static bool TryReadIntegrationStatus(string integrationPath, out string? status, out string? error)
    {
        status = null;
        error = null;
        try
        {
            using var document = JsonDocument.Parse(File.ReadAllText(integrationPath));
            if (!document.RootElement.TryGetProperty("status", out var statusElement))
            {
                error = "integration-result.json has no status property";
                return false;
            }

            status = statusElement.GetString();
            return true;
        }
        catch (Exception exception)
        {
            error = $"integration-result.json is unreadable: {exception.Message}";
            return false;
        }
    }

    private static bool TryReadRepositoryState(
        string statePath,
        out DelegationRepositoryKind repositoryKind,
        out string? delegatedWorktree,
        out string? error)
    {
        repositoryKind = DelegationRepositoryKind.None;
        delegatedWorktree = null;
        error = null;
        try
        {
            using var document = JsonDocument.Parse(File.ReadAllText(statePath));
            var root = document.RootElement;
            if (!TryReadRepositoryKind(root, out repositoryKind, out error))
            {
                return false;
            }

            if (TryGetStringProperty(root, "DelegatedWorktree", out delegatedWorktree)
                || TryGetStringProperty(root, "delegatedWorktree", out delegatedWorktree))
            {
                return true;
            }

            delegatedWorktree = null;
            return true;
        }
        catch (Exception exception)
        {
            error = $"delegation-repository-state.json is unreadable: {exception.Message}";
            return false;
        }
    }

    private static bool TryReadRepositoryKind(JsonElement root, out DelegationRepositoryKind repositoryKind, out string? error)
    {
        error = null;
        repositoryKind = DelegationRepositoryKind.None;
        JsonElement kindElement;
        if (root.TryGetProperty("RepositoryKind", out kindElement) || root.TryGetProperty("repositoryKind", out kindElement))
        {
            if (kindElement.ValueKind == JsonValueKind.String)
            {
                if (Enum.TryParse(kindElement.GetString(), ignoreCase: true, out repositoryKind)
                    && Enum.IsDefined(repositoryKind))
                {
                    return true;
                }

                error = "repositoryKind is not a recognized repository kind";
                return false;
            }

            if (kindElement.ValueKind == JsonValueKind.Number
                && kindElement.TryGetInt32(out var numericKind)
                && Enum.IsDefined(typeof(DelegationRepositoryKind), numericKind))
            {
                repositoryKind = (DelegationRepositoryKind)numericKind;
                return true;
            }

            error = "repositoryKind is not a recognized string or number";
            return false;
        }

        error = "delegation-repository-state.json has no repositoryKind property";
        return false;
    }

    private static bool TryGetStringProperty(JsonElement root, string propertyName, out string? value)
    {
        value = null;
        if (!root.TryGetProperty(propertyName, out var element) || element.ValueKind == JsonValueKind.Null)
        {
            return false;
        }

        value = element.GetString();
        return true;
    }
}

/// <summary>成果物ルートのライフサイクル保守を実行します。</summary>
public static class ArtifactRetentionManager
{
    /// <summary>期限切れ成果物の削除と未解決成果物の警告を実行します。</summary>
    public static void Maintain(string artifactRoot, Action<string> emit)
    {
        if (!Directory.Exists(artifactRoot))
        {
            return;
        }

        var cutoff = DateTime.UtcNow.AddDays(-ArtifactRetentionEvaluator.RetentionDays);
        foreach (var directory in Directory.EnumerateDirectories(artifactRoot))
        {
            var decision = ArtifactRetentionEvaluator.Evaluate(directory, cutoff);
            ApplyDecision(directory, decision, emit);
        }
    }

    private static void ApplyDecision(string directory, ArtifactRetentionDecision decision, Action<string> emit)
    {
        switch (decision.Action)
        {
            case ArtifactRetentionAction.Delete:
                Directory.Delete(directory, recursive: true);
                if (decision.Message is not null)
                {
                    emit(decision.Message);
                }
                break;
            case ArtifactRetentionAction.PendingReview:
            case ArtifactRetentionAction.RetainWithWarning:
                if (decision.Message is not null)
                {
                    emit(decision.Message);
                }
                break;
        }
    }
}
