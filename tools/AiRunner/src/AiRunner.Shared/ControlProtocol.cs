using System.Text.Json;

namespace AiRunner.Shared;

/// <summary>ビューアからCLIへ送る制御コマンドです。</summary>
public sealed record ControlCommand(string Command);

/// <summary>制御Named Pipeの行ベースプロトコルです。</summary>
public static class ControlProtocol
{
    /// <summary>委譲を終了するコマンド名です。</summary>
    public const string ExitCommand = "exit";

    /// <summary>認証完了を通知するコマンド名です。</summary>
    public const string AuthCompletedCommand = "auth_completed";

    /// <summary>終了コマンドを1行のJSONへシリアライズします。</summary>
    public static string SerializeExitCommand() =>
        JsonSerializer.Serialize(new ControlCommand(ExitCommand), ProgressProtocol.JsonOptions);

    /// <summary>認証完了コマンドを1行のJSONへシリアライズします。</summary>
    public static string SerializeAuthCompletedCommand() =>
        JsonSerializer.Serialize(new ControlCommand(AuthCompletedCommand), ProgressProtocol.JsonOptions);

    /// <summary>受信行が終了コマンドなら true を返します。</summary>
    public static bool TryParseExitCommand(string? line) => TryParseCommand(line, ExitCommand);

    /// <summary>受信行が認証完了コマンドなら true を返します。</summary>
    public static bool TryParseAuthCompletedCommand(string? line) => TryParseCommand(line, AuthCompletedCommand);

    private static bool TryParseCommand(string? line, string expected)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            return false;
        }

        try
        {
            var command = JsonSerializer.Deserialize<ControlCommand>(line, ProgressProtocol.JsonOptions);
            return string.Equals(command?.Command, expected, StringComparison.Ordinal);
        }
        catch (JsonException)
        {
            return string.Equals(line.Trim(), expected, StringComparison.Ordinal);
        }
    }
}
