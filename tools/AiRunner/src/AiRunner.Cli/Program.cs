namespace AiRunner.Cli;

/// <summary>外部AIレビュー実行（reviewサブコマンド）のCLIエントリポイントです。</summary>
public static class Program
{
    /// <summary>CLIエントリポイントです。</summary>
    public static async Task<int> Main(string[] args)
    {
        try
        {
            if (args.Length > 0 && string.Equals(args[0], "review", StringComparison.OrdinalIgnoreCase))
            {
                return await ReviewRunner.RunAsync(args[1..]).ConfigureAwait(false);
            }

            Console.Error.WriteLine("Usage: AiRunner.Cli review [options]");
            return 1;
        }
        catch (Exception exception)
        {
            Console.Error.WriteLine(exception.Message);
            return 1;
        }
    }
}
