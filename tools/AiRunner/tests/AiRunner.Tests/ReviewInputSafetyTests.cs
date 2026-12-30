using AiRunner.Cli;
using Xunit;

namespace AiRunner.Tests;

public sealed class ReviewInputSafetyTests
{
    [Theory]
    [InlineData(".env")]
    [InlineData("config/.env.local")]
    [InlineData(@"config\credentials.json")]
    [InlineData("private/id_ed25519")]
    [InlineData("certificate.pfx")]
    public void SensitivePathsStopReview(string path)
    {
        var ex = Assert.Throws<InvalidOperationException>(() => ReviewInputSafety.Validate([path], "diff", "context"));
        Assert.DoesNotContain(path, ex.Message);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void SyntheticCredentialStopsReviewWithoutLoggingValue(bool inContext)
    {
        var dummy = "ghp_" + new string('X', 36);
        var ex = Assert.Throws<InvalidOperationException>(() =>
            ReviewInputSafety.Validate(["file.cs"], inContext ? "diff" : "-token=" + dummy, inContext ? dummy : "context"));
        Assert.DoesNotContain(dummy, ex.Message);
    }

    [Fact]
    public void CleanFilesAndEnvTemplatesAllowed()
    {
        ReviewInputSafety.Validate(["src/app.cs", ".env.example", "config/.env.sample"], "+API_KEY=${API_KEY}", "rename method");
    }
}
