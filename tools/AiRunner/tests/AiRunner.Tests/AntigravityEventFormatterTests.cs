using AiRunner.Shared;
using Xunit;

namespace AiRunner.Tests;

public sealed class AntigravityEventFormatterTests
{
    [Fact]
    public void ParseStdout_TracksInitReadToolDeniedToolAndResult()
    {
        var formatter = new AntigravityEventFormatter();

        var init = formatter.ParseStdout("""{"event":"init","init":{"cwd":"C:\\repo"}}""");
        Assert.Equal("init", init.StageUpdate);
        Assert.Equal(@"C:\repo", formatter.InitCwd);

        var input = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"user_input","state":"DONE"}}""");
        Assert.Equal("user_input", input.StageUpdate);

        var readActive = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"tool","tool_name":"read_file","state":"ACTIVE","tool_info":{"parameters":{"Path":"C:\\repo\\a.cs"}}}}""");
        Assert.True(readActive.CountAsToolCall);
        Assert.Equal("tool:read_file", readActive.StageUpdate);
        Assert.Equal(ProgressKind.Read, Assert.Single(readActive.Events).Kind);
        Assert.Equal(@"C:\repo\a.cs", Assert.Single(readActive.Events).Detail);

        var mcpActive = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"tool","tool_name":"call_mcp_tool","state":"ACTIVE","tool_info":{"parameters":{"ServerName":"serena","ToolName":"find_symbol"}}}}""");
        Assert.True(mcpActive.CountAsToolCall);
        Assert.Equal("tool:call_mcp_tool", mcpActive.StageUpdate);
        var mcpEvent = Assert.Single(mcpActive.Events);
        Assert.Equal(ProgressKind.Tool, mcpEvent.Kind);
        Assert.Equal("MCP", mcpEvent.Phase);
        Assert.Equal("serena / find_symbol", mcpEvent.Detail);

        var mcpDone = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"tool","tool_name":"call_mcp_tool","state":"DONE","tool_info":{"parameters":{"ServerName":"serena","ToolName":"find_symbol"}}}}""");
        Assert.Equal(ProgressKind.Error, Assert.Single(mcpDone.Events).Kind);
        Assert.Contains("call_mcp_tool:find_symbol", formatter.NonReadOnlyToolsExecuted);

        var denied = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"tool","tool_name":"write_file","state":"ERROR"}}""");
        Assert.Single(formatter.NonReadOnlyToolsExecuted);
        Assert.Equal(ProgressKind.Warning, Assert.Single(denied.Events).Kind);

        var delta = formatter.ParseStdout("""{"event":"step_update","step_update":{"step_type":"agent_response","state":"ACTIVE","text_delta":"{\"summary\":\"ok\""}}""");
        Assert.Equal("responding", delta.StageUpdate);
        Assert.Equal("{\"summary\":\"ok\"", delta.AssistantTextChunk);

        var result = formatter.ParseStdout("""{"event":"result","result":{"status":"SUCCESS","response":"{\"summary\":\"ok\",\"findings\":[]}"}}""");
        Assert.Equal("result", result.StageUpdate);
        Assert.True(formatter.HasResult);
        Assert.Equal("SUCCESS", formatter.ResultStatus);
        Assert.Contains("\"summary\":\"ok\"", formatter.ResultResponse);
    }

    [Theory]
    [InlineData("write_file")]
    [InlineData("edit_file")]
    [InlineData("run_command")]
    public void ParseStdout_FlagsNonReadOnlyToolWhenDone(string toolName)
    {
        var formatter = new AntigravityEventFormatter();

        formatter.ParseStdout("{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"tool\",\"tool_name\":\"" + toolName + "\",\"state\":\"DONE\"}}");

        Assert.Contains(toolName, formatter.NonReadOnlyToolsExecuted);
    }

    [Theory]
    [InlineData("replace_content")]
    [InlineData("rename_symbol")]
    [InlineData("write_memory")]
    [InlineData("find_symbol")]
    [InlineData("get_and_send")]
    public void ParseStdout_FlagsAnyMcpToolWhenDone(string mcpToolName)
    {
        var formatter = new AntigravityEventFormatter();

        formatter.ParseStdout(
            "{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"tool\",\"tool_name\":\"call_mcp_tool\",\"state\":\"DONE\",\"tool_info\":{\"parameters\":{\"ServerName\":\"serena\",\"ToolName\":\"" + mcpToolName + "\"}}}}");

        Assert.Contains($"call_mcp_tool:{mcpToolName}", formatter.NonReadOnlyToolsExecuted);
    }

    [Theory]
    [InlineData("search_web")]
    [InlineData("read_url")]
    [InlineData("read_url_content")]
    public void ParseStdout_AllowsReadOnlyWebToolsWhenDone(string toolName)
    {
        var formatter = new AntigravityEventFormatter();

        var active = formatter.ParseStdout("{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"tool\",\"tool_name\":\"" + toolName + "\",\"state\":\"ACTIVE\"}}");
        formatter.ParseStdout("{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"tool\",\"tool_name\":\"" + toolName + "\",\"state\":\"DONE\"}}");

        Assert.Empty(formatter.NonReadOnlyToolsExecuted);
        if (toolName == "search_web")
        {
            Assert.Equal(ProgressKind.Search, Assert.Single(active.Events).Kind);
        }
    }

    [Fact]
    public void ParseStderr_DetectsDeadlineExceeded()
    {
        var formatter = new AntigravityEventFormatter();

        formatter.ParseStderr("AGY_ERROR: {\"status\":\"DEADLINE_EXCEEDED\",\"reason\":\"print_timeout\"}");

        Assert.True(formatter.SawDeadlineExceeded);
    }
}
