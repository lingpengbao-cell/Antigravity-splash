using System;
using System.Threading;
using AntigravitySplashLauncher;

internal static class StateWorker
{
    private static int Main(string[] args)
    {
        switch (args[0])
        {
            case "lock":
                return StateStore.WithWriteLock(SplashConfig.ConfigWriteMutexName, () =>
                {
                    Console.WriteLine("locked");
                    Console.Out.Flush();
                    Thread.Sleep(5000);
                    return 0;
                });
            case "install-state-race":
                StateStore.Update(state =>
                {
                    Console.WriteLine("locked");
                    Console.Out.Flush();
                    Thread.Sleep(1500);
                    state.IncrementAnimationPlayCount("pulse-dots");
                    state.AnimationCursor++;
                });
                return 0;
            case "increment":
                for (int i = 0; i < 50; i++)
                {
                    StateStore.Update(state =>
                    {
                        state.IncrementAnimationPlayCount("pulse-dots");
                        state.AnimationCursor++;
                    });
                }
                return 0;
            default:
                return 1;
        }
    }
}
