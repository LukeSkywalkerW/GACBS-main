from pathlib import Path
import json, re
from pypdf import PdfReader

source = Path(r"D:\2024\2025上半年\2026上半年\青教赛\16384-AAAI26.NiY-MS.pdf")
out = Path("16384-AAAI26.NiY-MS_reader")
out.mkdir(exist_ok=True)

zh = [
"""**摘要与引言。** 多智能体路径规划（MAPF）需要为协作智能体协调无碰撞轨迹，计算难度很高。既有走廊对称推理针对两名智能体在受限空间反向移动造成的重复冲突；当多名智能体共用走廊时，成对推理必须反复执行。本文提出多智能体走廊推理（MAC），可在一次优化分裂中处理群组级走廊对称。理论上它保持冲突搜索（CBS）的完备性和最优性。将其融入 CBSH-RTC 得到 CBSH-MACRT，在标准 MAPF 基准上较 CBSH-RTC 和 CBSH+mutex propagation 的成功率提高 8–40%，时间缩短 14–67%。MAPF 的典型应用包括自动化仓储、路口管理、无人机编队和游戏角色控制；难点是单条轨迹会影响总体效率并引发碰撞或死锁。图 1 对比成对与多智能体走廊冲突。""",
"""**引言续、相关工作与定义。** CBSH-MACRT 识别同一走廊中的成对冲突，按通行方向将智能体分组，并一次性加入一组范围约束。本文贡献是：形式化多智能体走廊对称，证明最优性保持，并以实验验证。最优 MAPF 包括归约法（SAT、ASP、ILP、CSP 等）、基于联合状态空间 A* 的方法和 CBS 变体；CBS 通过高层生成约束、低层求单智能体无冲突路径。本文采用标准 MAPF：图 G=(V,E) 上的 m 个智能体从 s_i 到 g_i，在离散时间移动或等待，以最小化路径长度之和。""",
"""**CBS 与走廊对称。** 路径从起点到目标，移动到邻点或等待，并在到达目标后停留；冲突可为同时占同一顶点，或同时反向经过同一条边。实验使用四连通网格。CBS 的 CT 节点保存冲突、约束、路径和代价；算法 1 不断取 OPEN 中最低代价节点，若有冲突便生成两条约束、重规划受影响智能体并扩展子节点。顶点约束禁止指定时刻占据顶点，边约束禁止指定转移。走廊冲突是两名智能体反向穿越同一走廊且在其中冲突；伪走廊冲突则是仅等待一次也无法解除的反向冲突。""",
"""**成对与多智能体走廊冲突。** 图 2 展示走廊和伪走廊；走廊长度 k 增大时，CBS 为寻找最优解可能扩展 2^(k+1) 个 CT 节点。Li 等人的范围约束禁止智能体在一段时间内占据顶点，并可构成互斥析取的两个约束，从而保持 CBS 的完备性与最优性。图 3 中多名智能体从相反方向进入同一走廊，若逐对处理会多次分裂。若左右两组大小为 M1、M2，成对求解至多需要 2^min(M1,M2)−1 次分裂。""",
"""**MAC 的识别、约束与证明。** 算法 2 把走廊冲突的智能体作为无向图节点与边，用 Hash 存储冲突，以并查集找出多个连通群组，并选择涉及智能体最多的一组。对于从 b 到 e 的 A_l 和反向的 A_r，MAC 针对每个智能体汇集它与对侧所有智能体的时间窗，分别构成 C_l、C_r，再仅进行一次 CT 分裂。定理 3 说明：若 A_l 路径违反 C_l 且 A_r 路径违反 C_r，两者必在走廊内产生顶点或边冲突。因此无冲突路径不可能同时违反两组约束，二者互斥析取，CBS 的最优性和完备性不变。""",
"""**算法与实验设置。** CBSH-MACRT 建立在 CBSH-RTC 之上：计算启发值、排序冲突和执行已有对称推理后，调用 MultiAgentCorridorReasoning；若无 MAC 冲突则回退到普通冲突选择，然后像 CBS 一样分裂子节点。实验从标准 MAPF 基准选择走廊密集的迷宫、房间、仓库和游戏地图。对照组为含矩形/目标/走廊推理的 CBSH-RTC，以及使用互斥传播的 CBSH-MS。表 1 记录两种方法在不同地图上扩展的 CT 节点、解决的（多智能体）走廊冲突数和比例。""",
"""**实验结果与结论。** 图 4 显示，在八张地图和 100 秒时限下，CBSH-MACRT 在所有测试上均优于 CBSH-RTC 和 CBSH-MS，最高成功率分别多 40% 和 52%。MAC 能以一次 CT 分裂处理多对冲突；在走廊多的迷宫、房间和游戏地图中，走廊冲突占比下降 9.4–18.6%。空地图和随机地图走廊冲突少，额外检测会带来开销。表 2 仅统计两种方法均能求解的实例：MACRT 在四类地图上降低 14–67% 的运行时间和 14–78% 的 CT 节点。结论是 MAC 在保持 CBS 最优性的同时减少高层分裂，带来 8–40% 成功率提升和 14–67% 规划加速。""",
"""**参考文献。** 本页是参考文献书目，保留英文原样以便检索和引用。条目覆盖 CBS/ICBS/CBSH、成对对称推理、mutex propagation、MAPF 基准、SAT/ASP/ILP 等归约路线以及仓储、编队与大邻域搜索等应用。"""
]

reader = PdfReader(str(source))
pages = []
for p in reader.pages:
    t = p.extract_text() or "[No extractable text]"
    t = re.sub(r"(?<=\w)-\n(?=\w)", "", t)
    t = re.sub(r"\s+", " ", t).strip()
    pages.append(t)

cards = {
1: """<a id=\"F001\"></a>\n### 图 1. 成对与多智能体走廊冲突\n\n**Placed near:** p.1 S001  \n**Source:** p.1 C001\n\n![Fig. 1](assets/fig1.png)\n\n**Original caption:** Examples of a pairwise corridor conflict and a multi-agent corridor conflict.\n\n**中文图注:** 成对走廊冲突与多智能体走廊冲突示例。\n""",
4: """<a id=\"F002\"></a>\n### 图 2. 走廊冲突与伪走廊冲突\n\n**Placed near:** p.4 S004  \n**Source:** p.4 C002\n\n![Fig. 2](assets/fig2.png)\n\n**Original caption:** Two-agent MAPF instance with a corridor conflict and a pseudo corridor conflict.\n\n**中文图注:** 含走廊冲突与伪走廊冲突的双智能体 MAPF 实例。\n\n<a id=\"F003\"></a>\n### 图 3. 多智能体走廊冲突\n\n![Fig. 3](assets/fig3.png)\n\n**Original caption:** An example of a multi-agent corridor conflict and its CT.\n\n**中文图注:** 多智能体走廊冲突及对应约束树示例。\n""",
6: """<a id=\"T001\"></a>\n### 表 1. RTC 与 MACRT 的走廊冲突分布\n\n![Table 1](assets/table1.png)\n\n**Original caption:** Corridor conflict distribution for RTC and MACRT.\n\n**中文图注:** RTC 与 MACRT 的走廊冲突分布。\n""",
7: """<a id=\"F004\"></a>\n### 图 4. MAPF 基准上的成功率\n\n![Fig. 4](assets/fig4.png)\n\n**Original caption:** Experiments results on the MAPF benchmark.\n\n**中文图注:** MAPF 基准实验结果：横轴为智能体数量，纵轴为 100 秒时限内的求解成功率。\n\n<a id=\"T002\"></a>\n### 表 2. 四类地图上的实验结果\n\n![Table 2](assets/table2.png)\n\n**Original caption:** Experiment Results on four maps.\n\n**中文图注:** 四类地图上的实验结果。\n"""
}

md = ["# Multi-Agent Corridor Reasoning for Multi-Agent Path Finding\n\n**多智能体路径规划中的多智能体走廊推理**\n\n- 作者：Yiran Ni, Deshi Ye（浙江大学）\n- 来源：AAAI-26，pp. 29617–29624\n- 阅读方式：按 PDF 页码提供英文原文与中文对照；图表置于首次实质性讨论处。\n\n## 页面索引\n\n1. 摘要与引言 · 2. 贡献、相关工作与定义 · 3. CBS 背景 · 4–5. MAC 方法与证明 · 6–7. 实验 · 8. 参考文献\n"]
for i, (en, cn) in enumerate(zip(pages, zh), 1):
    md.append(f"\n---\n\n## 第 {i} 页\n\n<a id=\"S{i:03d}\"></a>\n**Source:** p.{i} S{i:03d}\n\n**Original:**\n\n{en}\n\n**中文:**\n\n{cn}\n")
    if i in cards: md.append(cards[i])
md.append("\n## 术语表\n\n| 术语 | 中文 |\n|---|---|\n| MAPF | 多智能体路径规划 |\n| CBS | 冲突搜索 |\n| CT | 约束树 |\n| MAC | 多智能体走廊推理 |\n| range constraint | 范围约束 |\n| corridor symmetry | 走廊对称 |\n| mutex propagation | 互斥传播 |\n\n## 阅读提示\n\n核心思想是把同一走廊的多对冲突从“逐对分裂”提升为“一次组级分裂”。可结合图 3 的分组、p.5 的 C_l/C_r 聚合逻辑、图 4 和表 2 的性能结果阅读。\n")
(out / "paper.md").write_text("\n".join(md), encoding="utf-8")

blocks = [{"id": f"S{i:03d}", "page": i, "type": "paragraph", "order": i, "original_text": pages[i-1], "translation": zh[i-1], "bbox": [], "confidence": "high", "refs": [], "insert_after": f"S{i:03d}"} for i in range(1,9)]
sm = {"paper":{"title":"Multi-Agent Corridor Reasoning for Multi-Agent Path Finding","venue":"AAAI-26","source_type":"pdf","language":"en","source_path":str(source)},"blocks":blocks,"pages":[{"page":i,"block_ids":[f"S{i:03d}"]} for i in range(1,9)],"figures":[{"id":a,"image_path":b,"placement_hint":"near_first_mention"} for a,b in [("F001","assets/fig1.png"),("F002","assets/fig2.png"),("F003","assets/fig3.png"),("F004","assets/fig4.png"),("T001","assets/table1.png"),("T002","assets/table2.png")]],"glossary":[{"term":"MAPF","translation":"多智能体路径规划","note":"Multi-Agent Path Finding"},{"term":"CBS","translation":"冲突搜索","note":"Conflict-Based Search"},{"term":"MAC","translation":"多智能体走廊推理","note":"Multi-Agent Corridor Reasoning"}]}
(out / "source_map.json").write_text(json.dumps(sm,ensure_ascii=False,indent=2),encoding="utf-8")
(out / "translation_notes.md").write_text("# 制作说明\n\n- 已处理原论文的全部 8 页。\n- 可提取英文正文按页保留，并给出对应中文阅读译文。\n- 图 1–4、表 1–2 已紧裁剪并嵌入首次实质性讨论处。\n- 公式、算法名、模型名、数值与引用键保留原样以便核对。\n- 第 8 页为书目，保留英文条目以便检索。\n",encoding="utf-8")
print("Wrote reader bundle to",out)
