using System.Diagnostics;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using AiRunner.Cli;
using AiRunner.Progress;
using AiRunner.Shared;
using Xunit;

namespace AiRunner.Tests;

public sealed class AuthPromptTests
{
    [Theory]
    [InlineData("", "Error: Authentication required. Please run 'agent login' first, or set CURSOR_API_KEY environment variable.")]
    [InlineData("not logged in", "")]
    [InlineData("", "Please sign in to continue")]
    [InlineData("", "unauthenticated")]
    public void IsAuthenticationRequired_DetectsAuthErrors(string stdout, string stderr)
    {
        Assert.True(AuthRequirementDetector.IsAuthenticationRequired(stdout, stderr));
    }

    [Fact]
    public void IsAuthenticationRequired_DoesNotFlagUnrelatedErrors()
    {
        Assert.False(AuthRequirementDetector.IsAuthenticationRequired("compile error", "network timeout"));
    }

    [Theory]
    [InlineData("Cursor", @"C:\Users\example\AppData\Local\cursor-agent\agent.ps1", true)]
    [InlineData("Cursor", @"C:\Users\example\AppData\Local\cursor-agent\cursor-agent.ps1", true)]
    [InlineData("Codex", @"C:\nvm4w\nodejs\codex.ps1", true)]
    [InlineData("Antigravity", @"C:\Users\example\AppData\Local\agy\bin\agy.exe", true)]
    [InlineData("Cursor", @"C:\Windows\System32\cmd.exe", false)]
    [InlineData("Antigravity", @"C:\tmp\evil.exe", false)]
    public void IsAllowedCliExecutable_ValidatesKnownCliNames(string reviewer, string path, bool expected)
    {
        Assert.Equal(expected, AuthRequirementDetector.IsAllowedCliExecutable(reviewer, path));
    }

    [Fact]
    public void CreateLoginStartInfo_UsesShellExecuteNormalWindowAndFixedLoginArg()
    {
        var ps1Info = AuthWindowLauncher.CreateLoginStartInfo(new AuthPromptInfo(
            "Cursor",
            @"C:\Users\example\AppData\Local\cursor-agent\agent.ps1",
            "agent login"));
        Assert.True(ps1Info.UseShellExecute);
        Assert.Equal(ProcessWindowStyle.Normal, ps1Info.WindowStyle);
        Assert.Contains("-ExecutionPolicy Bypass", ps1Info.Arguments);
        Assert.Contains("login", ps1Info.Arguments);

        var exeInfo = AuthWindowLauncher.CreateLoginStartInfo(new AuthPromptInfo(
            "Antigravity",
            @"C:\Users\example\AppData\Local\agy\bin\agy.exe",
            "agy acp --login"));
        Assert.True(exeInfo.UseShellExecute);
        Assert.Equal(ProcessWindowStyle.Normal, exeInfo.WindowStyle);
        Assert.Equal("acp --login", exeInfo.Arguments);
        Assert.Equal("agy acp --login", AuthRequirementDetector.BuildDisplayCommand("Antigravity", @"C:\Users\example\AppData\Local\agy\bin\agy.exe"));

        Assert.Throws<InvalidOperationException>(() =>
            AuthWindowLauncher.CreateLoginStartInfo(new AuthPromptInfo("Cursor", @"C:\Windows\System32\cmd.exe", "cmd login")));
    }

    [Fact]
    public void ProgressViewModel_ExposesLoginButtonWhenAuthPromptApplied()
    {
        var vm = new ProgressViewModel("Cursor Review", "Cursor Review", "Waiting", hasArtifactPath: false);
        Assert.False(vm.HasAuthPrompt);
        Assert.False(vm.ShowLoginButton);

        var prompt = new AuthPromptInfo("Cursor", @"C:\cursor\agent.ps1", "agent login");
        vm.ApplyAuthPrompt(prompt);
        Assert.True(vm.HasAuthPrompt);
        Assert.True(vm.ShowLoginButton);
        Assert.Equal(prompt, vm.AuthPrompt);

        var vmFromSnapshot = new ProgressViewModel();
        vmFromSnapshot.ApplySnapshot(new ProgressSnapshot(null, 0, 0, [], AuthPrompt: prompt));
        Assert.True(vmFromSnapshot.HasAuthPrompt);
        Assert.True(vmFromSnapshot.ShowLoginButton);
    }

    [Fact]
    public async Task ProgressPipePublisher_DeliversAuthPromptInSnapshotAndWaitsForDelivery()
    {
        var pipeName = $"AiRunner.AuthTest.{Guid.NewGuid():N}";
        await using var publisher = new ProgressPipePublisher(pipeName);
        var prompt = new AuthPromptInfo("Cursor", @"C:\cursor\agent.ps1", "agent login");
        publisher.PublishAuthPrompt(prompt);

        var deliveryTask = publisher.WaitForDeliveryAsync(TimeSpan.FromSeconds(3));
        using var client = new NamedPipeClientStream(".", pipeName, PipeDirection.In, PipeOptions.Asynchronous);
        await client.ConnectAsync(3000);
        using var reader = new StreamReader(client, new UTF8Encoding(false));
        var line = await reader.ReadLineAsync();
        await deliveryTask;

        Assert.NotNull(line);
        var message = JsonSerializer.Deserialize<ProgressWireMessage>(line!, ProgressProtocol.JsonOptions);
        Assert.Equal("snapshot", message?.MessageType);
        Assert.Equal(prompt, message?.Snapshot?.AuthPrompt);
    }

    [Fact]
    public void ControlProtocol_ParsesAuthCompletedCommand()
    {
        Assert.True(ControlProtocol.TryParseAuthCompletedCommand(ControlProtocol.SerializeAuthCompletedCommand()));
        Assert.True(ControlProtocol.TryParseAuthCompletedCommand(ControlProtocol.AuthCompletedCommand));
        Assert.False(ControlProtocol.TryParseAuthCompletedCommand(ControlProtocol.SerializeExitCommand()));
    }

    [Fact]
    public async Task ControlPipeListener_SignalsAuthCompletedAndStillHandlesExit()
    {
        var pipeName = $"AiRunner.AuthCtrl.{Guid.NewGuid():N}";
        await using var listener = new ControlPipeListener(pipeName);

        var authWait = listener.WaitForAuthCompletedAsync(TimeSpan.FromSeconds(5), listener.ExitToken);
        await ControlPipeClient.SendAuthCompletedAsync(pipeName);
        Assert.True(await authWait);
        Assert.False(listener.ExitRequested);

        await ControlPipeClient.SendExitCommandAsync(pipeName);
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (!listener.ExitRequested && DateTime.UtcNow < deadline)
        {
            await Task.Delay(25);
        }
        Assert.True(listener.ExitRequested);
    }

    [Fact]
    public async Task ProgressPipePublisher_ClearsAuthPromptInSnapshot()
    {
        var pipeName = $"AiRunner.AuthClear.{Guid.NewGuid():N}";
        await using var publisher = new ProgressPipePublisher(pipeName);
        publisher.PublishAuthPrompt(new AuthPromptInfo("Cursor", @"C:\cursor\agent.ps1", "agent login"));
        publisher.ClearAuthPrompt();

        using var client = new NamedPipeClientStream(".", pipeName, PipeDirection.In, PipeOptions.Asynchronous);
        await client.ConnectAsync(3000);
        using var reader = new StreamReader(client, new UTF8Encoding(false));
        var line = await reader.ReadLineAsync();

        Assert.NotNull(line);
        var message = JsonSerializer.Deserialize<ProgressWireMessage>(line!, ProgressProtocol.JsonOptions);
        Assert.Equal("snapshot", message?.MessageType);
        Assert.Null(message?.Snapshot?.AuthPrompt);
    }

    [Fact]
    public void TrayIconHost_LoadsEmbeddedCustomIcon()
    {
        using var icon = TrayIconHost.LoadTrayIcon(out var ownsIcon);
        Assert.True(ownsIcon);
        Assert.NotNull(icon);
        Assert.True(icon.Width > 0);
        Assert.True(icon.Height > 0);
    }

    [Fact]
    public void ProgressViewModel_ResetForRetryClearsTerminalAndAuthState()
    {
        var vm = new ProgressViewModel();
        vm.ApplyEvent(new ProgressEvent(1, 1, DateTimeOffset.UtcNow, ProgressKind.Failed, "失敗", "auth error", null, true));
        vm.ApplyAuthPrompt(new AuthPromptInfo("Cursor", @"C:\cursor\agent.ps1", "agent login"));
        Assert.True(vm.IsTerminal);
        Assert.True(vm.HasAuthPrompt);

        vm.ResetForRetry();

        Assert.False(vm.IsTerminal);
        Assert.Equal(TerminalKind.None, vm.TerminalKind);
        Assert.False(vm.HasAuthPrompt);
        Assert.False(vm.ShowLoginButton);
        Assert.False(vm.IsAbnormalTerminal);
    }
}
