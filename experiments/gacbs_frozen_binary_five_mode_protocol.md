# GACBS 下一步实验协议

当前执行版以原 GACBS 论文实验为主线，完整协议见：

`outputs/researchwrite/gacbs-frozen-binary-five-mode-audit/drafts/experiment_protocol_v4_gacbs_aligned.md`

论文主集完整复现原 GACBS 的三张地图及 agent 档位：`maze-32-32-2`、`Paris_1_256`、`w_woundedcoast`，每个 map-agent 单元 25 个 random 场景，共 675 个实例。在其上运行 GACBS、GACBS-PC、Fixed-K1、Fixed-K8、Adaptive-K8，并在条件允许时复现 CPUCBS 和 MixCBS 背景基线。

五模式主实验为 3,375 次，高难度稳定性新增 600 次；dense200 作为机制补充集增加 1,000 次。若同时复现 CPUCBS 和 MixCBS，总计 6,325 次；最低核心为 4,975 次。

旧 dense200 不再承担总体性能主结论，仅用于走廊候选漏斗与认证负载。通用经典 CBS 的 8-map/1,200-instance 方案降为可选的外部有效性扩展。
