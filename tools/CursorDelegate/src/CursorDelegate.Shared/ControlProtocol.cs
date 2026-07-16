using System.Text.Json;

namespace CursorDelegate.Shared;

/// <summary>ビューアからCLIへ送る制御コマンドです。</summary>
public sealed record ControlCommand(string Command);

/// <summary>制御Named Pipeの行ベースプロトコルです。</summary>
public static class ControlProtocol
{
    /// <summary>委譲を終了するコマンド名です。</summary>
    public const string ExitCommand = "exit";

    /// <summary>終了コマンドを1行のJSONへシリアライズします。</summary>
    public static string SerializeExitCommand() =>
        JsonSerializer.Serialize(new ControlCommand(ExitCommand), ProgressProtocol.JsonOptions);

    /// <summary>受信行が終了コマンドなら true を返します。</summary>
    public static bool TryParseExitCommand(string? line)
    {
        if (string.IsNullOrWhiteSpace(line))
        {
            return false;
        }

        try
        {
            var command = JsonSerializer.Deserialize<ControlCommand>(line, ProgressProtocol.JsonOptions);
            return string.Equals(command?.Command, ExitCommand, StringComparison.Ordinal);
        }
        catch (JsonException)
        {
            return string.Equals(line.Trim(), ExitCommand, StringComparison.Ordinal);
        }
    }
}
