using AiRunner.Shared;
using Xunit;

namespace AiRunner.Tests;

public sealed class CodexEventFormatterTests
{
    [Fact]
    public void ParseStdout_TracksThreadTurnItemsAndCompletion()
    {
        var formatter = new CodexEventFormatter();

        var thread = formatter.ParseStdout("""{"type":"thread.started","thread_id":"t-123"}""");
        Assert.Equal("init", thread.StageUpdate);
        Assert.Equal("t-123", formatter.ThreadId);

        var turnStart = formatter.ParseStdout("""{"type":"turn.started"}""");
        Assert.Equal("user_input", turnStart.StageUpdate);

        var cmd = formatter.ParseStdout("""{"type":"item.started","item":{"type":"command_execution","command":"git diff"}}""");
        Assert.True(cmd.CountAsToolCall);
        Assert.Equal(ProgressKind.Read, Assert.Single(cmd.Events).Kind);

        var msg = formatter.ParseStdout("""{"type":"item.completed","item":{"type":"agent_message","text":"{\"summary\":\"ok\",\"findings\":[]}"}}""");
        Assert.Equal("responding", msg.StageUpdate);
        Assert.Equal("{\"summary\":\"ok\",\"findings\":[]}", formatter.FinalMessage);
        Assert.Equal("{\"summary\":\"ok\",\"findings\":[]}", msg.AssistantTextChunk);

        var done = formatter.ParseStdout("""{"type":"turn.completed","usage":{"input_tokens":100,"output_tokens":20}}""");
        Assert.Equal("result", done.StageUpdate);
        Assert.True(formatter.TurnCompleted);
        Assert.Contains("100", Assert.Single(done.Events).Detail);
    }

    [Fact]
    public void ParseStdout_CapturesTurnFailedModelError()
    {
        var formatter = new CodexEventFormatter();

        formatter.ParseStdout("""{"type":"turn.failed","error":{"message":"model_not_in_accessible_catalog"}}""");

        Assert.True(formatter.TurnFailed);
        Assert.Contains(formatter.Errors, error => error.Contains("model_not_in_accessible_catalog"));
    }
}
