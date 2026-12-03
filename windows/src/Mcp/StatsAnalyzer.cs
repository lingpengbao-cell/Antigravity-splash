using System;
using System.Collections.Generic;

namespace AntigravitySplashLauncher
{
    internal static class StatsAnalyzer
    {
        public static Dictionary<string, object> Analyze(List<RunRecord> allRuns, string animationFilter)
        {
            var filtered = new List<RunRecord>();
            foreach (var r in allRuns)
            {
                if (!string.IsNullOrEmpty(animationFilter) &&
                    !string.Equals(r.AnimationId, animationFilter, StringComparison.Ordinal))
                {
                    continue;
                }
                filtered.Add(r);
            }

            var readyList = new List<int>();
            double sumDuration = 0;
            int skipCount = 0;
            int timeoutCount = 0;
            int fallbackCount = 0;

            var byAnimation = new Dictionary<string, int>();
            var byMode = new Dictionary<string, int>();
            var byTheme = new Dictionary<string, int>();
            var byExitReason = new Dictionary<string, int>();

            foreach (var r in filtered)
            {
                if (r.AppReadyMs >= 0) readyList.Add(r.AppReadyMs);
                sumDuration += Math.Max(0, r.DurationMs);
                if (string.Equals(r.ExitReason, "skipped", StringComparison.OrdinalIgnoreCase)) skipCount++;
                if (string.Equals(r.ExitReason, "app-timeout", StringComparison.OrdinalIgnoreCase)) timeoutCount++;
                if (r.Fallback) fallbackCount++;

                Increment(byAnimation, string.IsNullOrEmpty(r.AnimationId) ? "gemini-hello" : r.AnimationId);
                Increment(byMode, string.IsNullOrEmpty(r.Mode) ? "unknown" : r.Mode);
                Increment(byTheme, string.IsNullOrEmpty(r.Theme) ? "unknown" : r.Theme);
                Increment(byExitReason, string.IsNullOrEmpty(r.ExitReason) ? "unknown" : r.ExitReason);
            }

            readyList.Sort();
            double avgReady = readyList.Count > 0 ? Average(readyList) : 0;
            double medReady = readyList.Count > 0 ? Percentile(readyList, 0.50) : 0;
            double p95Ready = readyList.Count > 0 ? Percentile(readyList, 0.95) : 0;
            int maxReady = readyList.Count > 0 ? readyList[readyList.Count - 1] : 0;

            double avgDuration = filtered.Count > 0 ? (sumDuration / filtered.Count) : 0;
            double skipRate = filtered.Count > 0 ? ((double)skipCount / filtered.Count) : 0;

            var runsOut = new List<object>(filtered.Count);
            foreach (var r in filtered) runsOut.Add(r.ToDict());

            var recommendations = ComputeRecommendations(filtered);

            return new Dictionary<string, object>
            {
                { "count", filtered.Count },
                { "runs", runsOut.ToArray() },
                { "summary", new Dictionary<string, object>
                    {
                        { "appReadyMs", new Dictionary<string, object>
                            {
                                { "avg", Math.Round(avgReady, 1) },
                                { "median", Math.Round(medReady, 1) },
                                { "p95", Math.Round(p95Ready, 1) },
                                { "max", maxReady }
                            }
                        },
                        { "avgDurationMs", Math.Round(avgDuration, 1) },
                        { "skipRate", Math.Round(skipRate, 4) },
                        { "skipCount", skipCount },
                        { "timeoutCount", timeoutCount },
                        { "fallbackCount", fallbackCount },
                        { "byAnimation", ToObjDict(byAnimation) },
                        { "byMode", ToObjDict(byMode) },
                        { "byTheme", ToObjDict(byTheme) },
                        { "byExitReason", ToObjDict(byExitReason) }
                    }
                },
                { "recommendations", recommendations.ToArray() }
            };
        }

        // SPEC §6.5: deterministic recommendations based on the most recent 20 non-preview runs
        private static List<object> ComputeRecommendations(List<RunRecord> runs)
        {
            var recs = new List<object>();
            if (runs == null || runs.Count == 0) return recs;

            int start = Math.Max(0, runs.Count - 20);
            var recent = runs.GetRange(start, runs.Count - start);
            int n = recent.Count;

            int timeouts = 0, skips = 0, fullCount = 0;
            double frameSum = 0;
            int frameN = 0;
            var readyVals = new List<int>();
            string lastFallbackAnim = null;

            foreach (var r in recent)
            {
                if (string.Equals(r.ExitReason, "app-timeout", StringComparison.OrdinalIgnoreCase)) timeouts++;
                if (string.Equals(r.ExitReason, "skipped", StringComparison.OrdinalIgnoreCase)) skips++;
                if (string.Equals(r.Mode, "full", StringComparison.OrdinalIgnoreCase)) fullCount++;
                if (r.AppReadyMs >= 0) readyVals.Add(r.AppReadyMs);
                if (r.AvgFrameMs > 0) { frameSum += r.AvgFrameMs; frameN++; }
                if (r.Fallback) lastFallbackAnim = r.AnimationId;
            }

            readyVals.Sort();
            double p95 = readyVals.Count > 0 ? Percentile(readyVals, 0.95) : 0;

            if ((double)timeouts / n >= 0.20)
            {
                int suggested = Math.Min(20000, Math.Max(4000, (int)Math.Round(p95 + 2000)));
                recs.Add(new Dictionary<string, object>
                {
                    { "id", "timeout-high" },
                    { "level", "warn" },
                    { "text", string.Format("最近 {0} 次冷启动中有 {1} 次等待应用超时，建议将 maxWaitForAppMs 调到 {2}ms。", n, timeouts, suggested) },
                    { "apply", new Dictionary<string, object>
                        {
                            { "readiness", new Dictionary<string, object> { { "maxWaitForAppMs", suggested } } }
                        }
                    }
                });
            }

            if ((double)skips / n >= 0.50)
            {
                recs.Add(new Dictionary<string, object>
                {
                    { "id", "skip-high" },
                    { "level", "info" },
                    { "text", string.Format("最近 {0} 次冷启动跳过率达到 {1:P0}，建议改用精简模式（compact）。", n, (double)skips / n) },
                    { "apply", new Dictionary<string, object>
                        {
                            { "playback", new Dictionary<string, object> { { "playMode", "compact" } } }
                        }
                    }
                });
            }

            if (readyVals.Count > 0 && p95 < 1500 && (double)fullCount / n >= 0.50)
            {
                recs.Add(new Dictionary<string, object>
                {
                    { "id", "fast-app" },
                    { "level", "info" },
                    { "text", "Antigravity 启动很快（P95 < 1500ms），动画总时长主要由动画本身决定，觉得长可以改用精简模式（compact）。" },
                    { "apply", new Dictionary<string, object>
                        {
                            { "playback", new Dictionary<string, object> { { "playMode", "compact" } } }
                        }
                    }
                });
            }

            if (frameN > 0 && (frameSum / frameN) > 12.0)
            {
                recs.Add(new Dictionary<string, object>
                {
                    { "id", "slow-frames" },
                    { "level", "warn" },
                    { "text", string.Format("近期平均帧耗时较高（{0:F1}ms > 12ms），建议改用极简模式（minimal）或更换更轻量的动画。", frameSum / frameN) }
                });
            }

            if (!string.IsNullOrEmpty(lastFallbackAnim))
            {
                recs.Add(new Dictionary<string, object>
                {
                    { "id", "fallback" },
                    { "level", "warn" },
                    { "text", string.Format("近期发生过动画出错兜底（当前记录：{0}），请查看日志：{1}", lastFallbackAnim, Paths.LastRunLogPath) }
                });
            }

            return recs;
        }

        private static void Increment(Dictionary<string, int> dict, string key)
        {
            int c;
            dict.TryGetValue(key, out c);
            dict[key] = c + 1;
        }

        private static Dictionary<string, object> ToObjDict(Dictionary<string, int> dict)
        {
            var r = new Dictionary<string, object>();
            foreach (var kv in dict) r[kv.Key] = kv.Value;
            return r;
        }

        private static double Average(List<int> list)
        {
            double s = 0;
            for (int i = 0; i < list.Count; i++) s += list[i];
            return s / list.Count;
        }

        private static double Percentile(List<int> sorted, double p)
        {
            if (sorted.Count == 0) return 0;
            if (sorted.Count == 1) return sorted[0];
            double idx = p * (sorted.Count - 1);
            int lo = (int)Math.Floor(idx);
            int hi = (int)Math.Ceiling(idx);
            if (lo == hi) return sorted[lo];
            return sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo);
        }
    }
}
