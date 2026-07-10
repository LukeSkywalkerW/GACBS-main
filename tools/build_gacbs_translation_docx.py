from __future__ import annotations

from pathlib import Path

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor


OUT = Path("GACBS_中英对照翻译.docx")


def set_run_font(run, ascii_font="Times New Roman", east_asia_font="SimSun", size=10.5):
    run.font.name = ascii_font
    run.font.size = Pt(size)
    run._element.rPr.rFonts.set(qn("w:eastAsia"), east_asia_font)


def set_para(paragraph, first_line=False, space_after=5):
    pf = paragraph.paragraph_format
    pf.line_spacing = 1.15
    pf.space_after = Pt(space_after)
    if first_line:
        pf.first_line_indent = Cm(0.74)


def add_text(paragraph, text, lang="en", bold=False, italic=False, color=None, size=10.5):
    run = paragraph.add_run(text)
    if lang == "zh":
        set_run_font(run, "Times New Roman", "SimSun", size)
    else:
        set_run_font(run, "Times New Roman", "SimSun", size)
    run.bold = bold
    run.italic = italic
    if color:
        run.font.color.rgb = RGBColor(*color)
    return run


def add_pair(doc, en, zh, kind="body"):
    if kind == "heading":
        p_en = doc.add_paragraph()
        set_para(p_en, space_after=2)
        add_text(p_en, en, "en", bold=True, size=13)
        p_zh = doc.add_paragraph()
        set_para(p_zh, space_after=8)
        add_text(p_zh, zh, "zh", bold=True, size=13)
        return
    if kind == "title":
        p_en = doc.add_paragraph()
        p_en.alignment = WD_ALIGN_PARAGRAPH.CENTER
        set_para(p_en, space_after=2)
        add_text(p_en, en, "en", bold=True, size=16)
        p_zh = doc.add_paragraph()
        p_zh.alignment = WD_ALIGN_PARAGRAPH.CENTER
        set_para(p_zh, space_after=10)
        add_text(p_zh, zh, "zh", bold=True, size=16)
        return
    if kind == "code":
        p_en = doc.add_paragraph()
        set_para(p_en, space_after=2)
        run = add_text(p_en, en, "en", size=9)
        run.font.name = "Consolas"
        run._element.rPr.rFonts.set(qn("w:eastAsia"), "SimSun")
        p_zh = doc.add_paragraph()
        set_para(p_zh, space_after=8)
        add_text(p_zh, zh, "zh", size=10)
        return

    p_en = doc.add_paragraph()
    set_para(p_en, first_line=True, space_after=2)
    add_text(p_en, en, "en", size=10.5)
    p_zh = doc.add_paragraph()
    set_para(p_zh, first_line=True, space_after=8)
    add_text(p_zh, zh, "zh", size=10.5)


def add_page_number_footer(section):
    footer = section.footer
    p = footer.paragraphs[0]
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = p.add_run()
    set_run_font(run, size=9)
    fld_begin = OxmlElement("w:fldChar")
    fld_begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = "PAGE"
    fld_sep = OxmlElement("w:fldChar")
    fld_sep.set(qn("w:fldCharType"), "separate")
    fld_text = OxmlElement("w:t")
    fld_text.text = "1"
    fld_end = OxmlElement("w:fldChar")
    fld_end.set(qn("w:fldCharType"), "end")
    run._r.append(fld_begin)
    run._r.append(instr)
    run._r.append(fld_sep)
    run._r.append(fld_text)
    run._r.append(fld_end)


PAIRS = [
    ("GPU-accelerated Conflict-based Search for Multi-agent Embodied Intelligence",
     "面向多智能体具身智能的 GPU 加速 Conflict-based Search",
     "title"),
    ("Mingkai Tang, Ren Xin, Chao Fang, Yuanhang Li, Hongji Liu, Jin Wu",
     "Mingkai Tang、Ren Xin、Chao Fang、Yuanhang Li、Hongji Liu、Jin Wu",
     "body"),
    ("Affiliations: The Hong Kong University of Science and Technology; Nanjing University.",
     "作者单位：香港科技大学；南京大学。",
     "body"),
    ("Abstract: Embodied intelligence applications, such as autonomous robotics and smart transportation systems, require efficient coordination of multiple agents in dynamic environments. A critical challenge in this domain is the multi-agent pathfinding (MAPF) problem, which ensures that agents can navigate conflict-free while optimizing their paths. Conflict-based search (CBS) is a well-established two-level solver for the MAPF problem.",
     "摘要：自主机器人、智能交通系统等具身智能应用，需要在动态环境中高效协调多个智能体。该领域的一项关键挑战是 multi-agent pathfinding (MAPF) 问题，它要求智能体在优化路径的同时实现无冲突导航。Conflict-based search (CBS) 是一种成熟的、用于求解 MAPF 问题的两层求解器。",
     "body"),
    ("However, as the scale of the problem expands, the computation time becomes a significant challenge for the implementation of CBS. Previous optimizations have mainly focused on reducing the number of nodes explored by the high-level or low-level solver. This paper takes a different perspective by proposing a parallel version of CBS, namely GPU-accelerated conflict-based search (GACBS), which significantly exploits the parallel computing capabilities of GPU.",
     "然而，随着问题规模扩大，计算时间成为 CBS 实现中的重要挑战。以往优化主要集中在减少高层或低层求解器探索的节点数量。本文从不同视角出发，提出 CBS 的并行版本，即 GPU-accelerated conflict-based search (GACBS)，以充分利用 GPU 的并行计算能力。",
     "body"),
    ("GACBS employs a task coordination framework to enable collaboration between the high-level and low-level solvers with lightweight synchronous operations. Moreover, GACBS leverages a parallel low-level solver, called GATSA, to efficiently find the shortest path for a single agent under constraints. Experimental results show that the proposed GACBS significantly outperforms CPU-based CBS, with the maximum speedup ratio reaching over 46.",
     "GACBS 采用任务协调框架，使高层求解器与低层求解器能够通过轻量级同步操作进行协作。此外，GACBS 使用名为 GATSA 的并行低层求解器，在约束条件下高效寻找单个智能体的最短路径。实验结果表明，所提出的 GACBS 显著优于基于 CPU 的 CBS，最大加速比超过 46。",
     "body"),
    ("Keywords: Conflict-based search (CBS), GPU parallel computing, multi-agent pathfinding (MAPF), multi-agent system, planning.",
     "关键词：Conflict-based search (CBS), GPU parallel computing, multi-agent pathfinding (MAPF), multi-agent system, planning.",
     "body"),
    ("Citation: M. Tang, R. Xin, C. Fang, Y. Li, H. Liu, J. Wu. GPU-accelerated conflict-based search for multi-agent embodied intelligence. Machine Intelligence Research, vol. 22, no. 4, pp. 641-654, 2025. http://doi.org/10.1007/s11633-025-1568-y",
     "引用格式：M. Tang, R. Xin, C. Fang, Y. Li, H. Liu, J. Wu. GPU-accelerated conflict-based search for multi-agent embodied intelligence. Machine Intelligence Research, vol. 22, no. 4, pp. 641-654, 2025. http://doi.org/10.1007/s11633-025-1568-y",
     "body"),
    ("1 Introduction", "1 引言", "heading"),
    ("In recent years, the field of embodied intelligence has witnessed significant advancements, with applications ranging from autonomous robotics and smart transportation systems to interactive gaming and virtual agents. These systems rely on the ability to perceive, reason, and act within complex environments, often involving multiple agents that must coordinate their actions to achieve shared goals. As the complexity and scale of these applications increase, the need for efficient coordination mechanisms becomes paramount.",
     "近年来，具身智能领域取得了显著进展，其应用范围从自主机器人、智能交通系统扩展到交互式游戏和虚拟智能体。这些系统依赖于在复杂环境中感知、推理和行动的能力，并且通常涉及多个必须协调行动以实现共同目标的智能体。随着这些应用的复杂度和规模不断提高，对高效协调机制的需求变得尤为重要。",
     "body"),
    ("One critical challenge in this domain is the multi-agent pathfinding (MAPF) problem, which plays a vital role in ensuring that multiple agents can navigate their environments without conflict while optimizing their paths. The solver of the MAPF problem has been widely used in diverse applications, including aircraft towing vehicles, traffic management, mail sortation, and video games.",
     "该领域的一项关键挑战是 multi-agent pathfinding (MAPF) 问题。MAPF 对确保多个智能体在优化路径的同时无冲突地在环境中导航具有重要作用。MAPF 问题求解器已经广泛应用于多种场景，包括飞机牵引车、交通管理、邮件分拣和电子游戏等。",
     "body"),
    ("In practice, the calculation time is the most significant bottleneck in solving MAPF problems. Optimal solving of the MAPF problem has been proven to be NP-hard in many settings, including general graphs, planar graphs, and 2D grid graphs, implying that the calculation time will grow exponentially with an increasing number of agents.",
     "在实践中，计算时间是求解 MAPF 问题时最显著的瓶颈。MAPF 问题的最优求解在许多设置下已被证明是 NP-hard 的，包括一般图、平面图和二维网格图；这意味着随着智能体数量增加，计算时间将呈指数级增长。",
     "body"),
    ("Excessively long calculation time is unacceptable in some practical applications. For example, if the calculation time of the path of the delivery robot in a warehouse is too long, the throughput rate of the logistics system will decrease, resulting in economic losses.",
     "在某些实际应用中，过长的计算时间是不可接受的。例如，如果仓库配送机器人的路径计算时间过长，物流系统的吞吐率就会下降，从而造成经济损失。",
     "body"),
    ("Conflict-based search (CBS) is a prevalent two-level solver for addressing the MAPF problem. The high-level solver constructs a constraint tree (CT) to assign time-space constraints for each agent to avoid collisions, and the low-level solver calculates a path under these constraints, including both the vertex constraints and edge constraints.",
     "Conflict-based search (CBS) 是一种常用的、用于求解 MAPF 问题的两层求解器。高层求解器构建 constraint tree (CT)，为每个智能体分配时空约束以避免碰撞；低层求解器则在这些约束下计算路径，约束包括顶点约束和边约束。",
     "body"),
    ("Prior arts mainly enable efficient CBS by reducing the number of nodes explored by the high-level or low-level solver. Beyond the above techniques, to improve the efficiency of time-consuming algorithms, GPU-acceleration has been a promising approach in recent years. However, there has been no research exploring GPU-acceleration specifically for CBS computing.",
     "已有研究主要通过减少高层或低层求解器探索的节点数量来提高 CBS 效率。除上述技术外，为提升耗时算法的效率，GPU 加速近年来已成为一种有前景的方法。然而，目前尚无研究专门探索 CBS 计算的 GPU 加速。",
     "body"),
    ("This paper takes a new perspective to improve the computational efficiency of CBS by significantly exploiting the parallel computing capabilities of the GPU. The deployment of GPU acceleration for the CBS algorithm presents several challenges.",
     "本文采用新的视角，通过充分发挥 GPU 的并行计算能力来提升 CBS 的计算效率。将 GPU 加速应用于 CBS 算法会面临若干挑战。",
     "body"),
    ("First, the CBS algorithm is a two-level structure with a high degree of coupling, which complicates the decomposition of the computation process into components with low data dependency. This decomposition is crucial for effective parallel computation.",
     "首先，CBS 算法具有高度耦合的两层结构，这使得将计算过程分解为低数据依赖组件变得复杂。而这种分解对于有效并行计算至关重要。",
     "body"),
    ("Second, the synchronous operations among different components must be lightweight, as heavy synchronous operations can significantly limit the parallel capabilities of the GPU. Third, a concurrent pathfinding solver for single-agent must be developed within the CBS algorithm. This solver should work in cooperation with the high-level solver while considering the relevant constraints.",
     "其次，不同组件之间的同步操作必须保持轻量，因为繁重的同步操作会显著限制 GPU 的并行能力。第三，必须在 CBS 算法内部开发一个用于单智能体的并发路径查找求解器；该求解器需要在考虑相关约束的同时与高层求解器协同工作。",
     "body"),
    ("In this work, we propose the GPU-accelerated conflict-based search, namely GACBS, to significantly improve the computational performance of the CBS by efficiently leveraging GPU parallelism.",
     "在本文中，我们提出 GPU-accelerated conflict-based search，即 GACBS，通过高效利用 GPU 并行性显著提升 CBS 的计算性能。",
     "body"),
    ("GACBS utilizes the task coordination framework (TCF) to facilitate cooperation between two-level solvers with lightweight synchronous operations based on the observation that the expansion of different CT nodes is independent once the constraints are determined.",
     "GACBS 使用 task coordination framework (TCF) 促进两层求解器之间通过轻量级同步操作进行协作。其依据是：一旦约束确定，不同 CT 节点的扩展彼此独立。",
     "body"),
    ("For the low-level solver of GACBS, the GPU-accelerated time-space A* (GATSA) algorithm is proposed to compute the optimal path for an individual agent under constraints concurrently. In addition, we conduct experimental evaluations to demonstrate the effectiveness and efficiency of the GACBS algorithm.",
     "针对 GACBS 的低层求解器，本文提出 GPU-accelerated time-space A* (GATSA) 算法，用于并发计算单个智能体在约束下的最优路径。此外，本文开展实验评估，以展示 GACBS 算法的有效性和效率。",
     "body"),
    ("Our experimental results indicate that GACBS significantly outperforms CPU-based CBS with a maximal speedup ratio of over 46. To the best of our knowledge, GACBS is the first work to parallelize the solver for the MAPF problem on the GPU, considering the conflict between different agents.",
     "实验结果表明，GACBS 显著优于基于 CPU 的 CBS，最高加速比超过 46。据我们所知，GACBS 是首个在考虑不同智能体之间冲突的前提下，在 GPU 上并行化 MAPF 问题求解器的工作。",
     "body"),
    ("2 Related work", "2 相关工作", "heading"),
    ("CBS developments. CBS is a popular algorithm for solving the MAPF problem. Several variants of CBS have been proposed to improve its computing efficiency, which can be roughly divided into two categories.",
     "CBS 的发展。CBS 是求解 MAPF 问题的一种流行算法。为提高其计算效率，已有研究提出了多种 CBS 变体，大体可分为两类。",
     "body"),
    ("The first category is to reduce the node number of the high-level solver. For example, the symmetry breaking CBS algorithm and the mutex-propagation CBS algorithm reduce the number of high-level solver nodes through the integration of multiple constraints into a novel consolidated constraint in some complex scenarios.",
     "第一类方法是减少高层求解器的节点数量。例如，symmetry breaking CBS 算法和 mutex-propagation CBS 算法在一些复杂场景中将多个约束整合为新的合并约束，从而减少高层求解器的节点数。",
     "body"),
    ("The second category is to reduce the node numbers of the low-level solver. The CBS algorithm with temporal jump point search reduces the node number of the low-level solver by pruning redundant moves.",
     "第二类方法是减少低层求解器的节点数量。结合 temporal jump point search 的 CBS 算法通过剪除冗余移动来减少低层求解器的节点数量。",
     "body"),
    ("This paper provides another angle to improve the efficiency of CBS by performing parallel computing on a GPU. The main focus of this paper is to explore the efficient implementation of the CBS algorithm on GPU, which is orthogonal to most newly proposed techniques on CBS, i.e., most of them could also enjoy GPU acceleration. Enabling GPU acceleration with these techniques will be considered in our future work.",
     "本文从另一个角度提升 CBS 效率，即在 GPU 上执行并行计算。本文的重点是探索 CBS 算法在 GPU 上的高效实现，这与大多数新近提出的 CBS 技术是正交的，也就是说这些技术大多同样可以受益于 GPU 加速。未来工作将考虑将 GPU 加速与这些技术结合。",
     "body"),
    ("GPU acceleration in pathfinding tasks. GPU acceleration plays an important role in pathfinding tasks. For instance, a parallel breadth-first search employing a three-layer kernel arrangement strategy was proposed. A variant of the A* algorithm has also been presented, enabling the acceleration of individual agents' search through a highly parallelized approach.",
     "路径查找任务中的 GPU 加速。GPU 加速在路径查找任务中发挥着重要作用。例如，已有研究提出了采用三层 kernel 布置策略的并行 breadth-first search；也有研究提出 A* 算法的一种变体，通过高度并行化方法加速单个智能体的搜索。",
     "body"),
    ("However, these works only focus on single-agent pathfinding (SAPF) problems. The multi-agent A* search algorithms address the problem of finding the shortest path in a graph for many agents, while these approaches do not consider conflicts between different agents, which may result in safety hazards.",
     "然而，这些工作仅关注 single-agent pathfinding (SAPF) 问题。multi-agent A* search 算法处理的是为多个智能体在图中寻找最短路径的问题，但这些方法没有考虑不同智能体之间的冲突，因而可能带来安全隐患。",
     "body"),
    ("To the best of our knowledge, our proposed method is the first to enable GPU acceleration on the MAPF problem, which needs to consider conflicts between different agents.",
     "据我们所知，本文提出的方法是首个在需要考虑不同智能体冲突的 MAPF 问题上实现 GPU 加速的方法。",
     "body"),
    ("3 Problem formulation", "3 问题表述", "heading"),
    ("The MAPF problem is defined on a graph G = (V, E) with n agents, denoted as A = {a0, a1, ..., an-1}. Each agent ai has a designated start node si and a goal node gi. At every time step, every agent has the option to either remain in the current node or traverse to one of the neighboring nodes.",
     "MAPF 问题定义在图 G = (V, E) 上，其中包含 n 个智能体，记为 A = {a0, a1, ..., an-1}。每个智能体 ai 都有指定的起点节点 si 和目标节点 gi。在每一个时间步，每个智能体都可以选择停留在当前节点，或移动到相邻节点之一。",
     "body"),
    ("Let N(vi) represent the set of possible nodes that an agent can occupy in the next time step when it is currently located at node vi, e.g., N(vi) = {vi} union {u | (vi, u) in E}, where u denotes the adjacent vertex of vi.",
     "令 N(vi) 表示当智能体当前位于节点 vi 时，其在下一时间步可能占据的节点集合。例如，N(vi) = {vi} ∪ {u | (vi, u) ∈ E}，其中 u 表示 vi 的相邻顶点。",
     "body"),
    ("The objective of the MAPF problem is to determine a set of collision-free paths for each agent, starting from their respective start nodes and ending at their goal nodes. The primary aim is to minimize the total cost of all the paths.",
     "MAPF 问题的目标是为每个智能体确定一组无碰撞路径，使其从各自的起点节点出发并到达目标节点。主要目标是最小化所有路径的总成本。",
     "body"),
    ("The path of agent i can be denoted as Pi_i = (v_i0, v_i1, ..., v_i c(Pi_i)), where v_i0 = si, v_i c(Pi_i) = gi, and v_i j+1 belongs to N(v_i j) for every j in [0, c(Pi_i)). The variable c(Pi_i) represents the time step of reaching the goal without movement. The path cost of the agent ai is defined the same as c(Pi_i), and the path cost of all agents is defined as the sum of their path costs.",
     "智能体 i 的路径可表示为 Pi_i = (v_i0, v_i1, ..., v_i c(Pi_i))，其中 v_i0 = si，v_i c(Pi_i) = gi，并且对区间 [0, c(Pi_i)) 内的每个 j，都有 v_i j+1 属于 N(v_i j)。变量 c(Pi_i) 表示在不再移动的情况下到达目标的时间步。智能体 ai 的路径成本定义为 c(Pi_i)，所有智能体的路径成本则定义为各自路径成本之和。",
     "body"),
    ("In a collision-free path set, no two agents can occupy the same node (vertex conflict) or traverse the same edge (edge conflict) at the same time step. It is assumed that once each agent has completed its designated path, it will remain at its goal node without incurring additional costs until all agents have successfully reached their respective goal nodes.",
     "在无碰撞路径集合中，任意两个智能体不能在同一时间步占据同一节点（顶点冲突），也不能在同一时间步通过同一条边（边冲突）。本文假设每个智能体一旦完成其指定路径，就会停留在目标节点，且不产生额外成本，直到所有智能体都成功到达各自的目标节点。",
     "body"),
    ("4 Preliminary: Conflict-base search", "4 预备知识：Conflict-based Search", "heading"),
    ("The CBS algorithm is a well-established method for solving the MAPF problem. It comprises a high-level solver and a low-level solver. The high-level solver is responsible for constructing a CT that ensures conflict avoidance among various agents. The low-level solver is tasked with calculating the path of an agent while adhering to specified constraints. Within the CT, each node maintains information about the constraint set, the path of each agent, and the total cost.",
     "CBS 算法是求解 MAPF 问题的一种成熟方法。它由高层求解器和低层求解器构成。高层求解器负责构建 CT，以确保不同智能体之间避免冲突；低层求解器负责在遵守指定约束的情况下计算智能体路径。在 CT 中，每个节点维护约束集合、每个智能体的路径以及总成本等信息。",
     "body"),
    ("Two distinct categories of constraints are considered in the CBS algorithm. The vertex constraint is denoted as (ai, t, v), indicating that agent ai is prohibited from occupying vertex v at the time step t. The edge constraint is denoted as (ai, t, v, u), indicating that the agent ai is not allowed to move from vertex v to vertex u at the time step t.",
     "CBS 算法考虑两类不同约束。顶点约束记为 (ai, t, v)，表示禁止智能体 ai 在时间步 t 占据顶点 v。边约束记为 (ai, t, v, u)，表示不允许智能体 ai 在时间步 t 从顶点 v 移动到顶点 u。",
     "body"),
    ("The pseudocode of the CBS algorithm is presented in Algorithm 1. At the beginning of the high-level solver, a root node is constructed by calling the low-level solver to calculate the shortest path for each agent with an empty constraint set. The low-level solver is implemented using the A* algorithm, which calculates the shortest path from an agent's start node to its goal node while considering constraints.",
     "CBS 算法的伪代码见算法 1。在高层求解器开始时，通过调用低层求解器，在空约束集合下为每个智能体计算最短路径，从而构造根节点。低层求解器使用 A* 算法实现，在考虑约束的情况下计算智能体从起点节点到目标节点的最短路径。",
     "body"),
    ("A heap data structure is employed to maintain the node with the lowest cost, denoted as OPEN. During each iteration, the node with the lowest cost is extracted from the heap and subsequently examined for any potential conflicts among different agents. If no conflict is detected, the optimal solution is identified and the algorithm returns the paths stored in the node.",
     "算法使用堆数据结构维护成本最低的节点，记为 OPEN。在每次迭代中，从堆中取出成本最低的节点，随后检查不同智能体之间是否存在潜在冲突。如果没有检测到冲突，则认为已经找到最优解，算法返回该节点中存储的路径。",
     "body"),
    ("Conversely, if a conflict is found, two child nodes are created by duplicating all data from the parent node. Additionally, two constraints are generated based on the earliest conflict and put into each of the child nodes. The low-level solver is then called to re-plan the path of the agent, considering the updated set of constraints for each child node. If the new path is successfully discovered, the child node is added to the heap. Following these steps, the algorithm proceeds to the next iteration.",
     "相反，如果发现冲突，则通过复制父节点的全部数据创建两个子节点。同时，根据最早发生的冲突生成两个约束，并分别放入两个子节点。随后调用低层求解器，在每个子节点更新后的约束集合下重新规划相应智能体的路径。如果成功找到新路径，则将该子节点加入堆中。完成这些步骤后，算法进入下一次迭代。",
     "body"),
    ("Algorithm 1. CBS high-level solver: initialize the root node; compute paths for all agents under an empty constraint set; repeatedly pop the minimum-cost CT node from OPEN; if no earliest collision exists, return paths; otherwise build constraints, create child nodes, replan the constrained agent path, and push feasible child nodes back to OPEN.",
     "算法 1。CBS 高层求解器：初始化根节点；在空约束集合下计算所有智能体的路径；反复从 OPEN 中弹出成本最小的 CT 节点；如果不存在最早冲突，则返回路径；否则构造约束、创建子节点、重新规划受约束智能体的路径，并将可行子节点压回 OPEN。",
     "code"),
    ("The CBS algorithm operates sequentially, which aligns with the properties of the CPU. To date, research on GPU parallelization for CBS has not been conducted, which limits its ability to leverage the enhanced computational performance provided by GPU architectures.",
     "CBS 算法以串行方式运行，这与 CPU 的特性相吻合。迄今为止，尚未有针对 CBS 的 GPU 并行化研究，这限制了它利用 GPU 架构增强计算性能的能力。",
     "body"),
    ("This work bridges this research gap through GACBS, which incorporates several techniques for parallelizing high-density computing components, such as the collision checking and the low-level solver. Additionally, GACBS introduces the TCF to aid in managing the control flow among the various components, aligning with the characteristics of GPU architectures.",
     "本文通过 GACBS 弥补这一研究空白。GACBS 引入若干技术，对碰撞检查和低层求解器等高密度计算组件进行并行化。此外，GACBS 引入 TCF，以辅助管理各组件之间的控制流，使其与 GPU 架构特性相匹配。",
     "body"),
    ("5 GPU-accelerated conflict-based search", "5 GPU 加速 Conflict-based Search", "heading"),
    ("We present GACBS, a parallel processing algorithm that leverages a two-level solver to significantly boost CBS efficiency through GPU acceleration. GACBS integrates three core components: the TCF, high-level solver, and low-level solver.",
     "我们提出 GACBS，这是一种并行处理算法，它利用两层求解器，通过 GPU 加速显著提升 CBS 效率。GACBS 集成了三个核心组件：TCF、高层求解器和低层求解器。",
     "body"),
    ("The TCF facilitates inter-solver communication, while the high-level solver constructs the CT and generates the task list. Notably, the proposed parallel GATSA algorithm serves as the low-level solver, determining optimal paths for agents based on assigned tasks. This framework efficiently tackles the challenges of MAPF problems on GPU acceleration.",
     "TCF 促进求解器之间的通信，高层求解器构建 CT 并生成任务列表。值得注意的是，本文提出的并行 GATSA 算法作为低层求解器，根据分配的任务确定智能体的最优路径。该框架有效应对了 MAPF 问题在 GPU 加速中的挑战。",
     "body"),
    ("5.1 Task coordination framework", "5.1 任务协调框架", "heading"),
    ("In GPU programming, the time-consuming synchronous operations between different thread blocks often serve as the bottleneck for the entire parallel algorithm, posing a significant challenge to efficiency improvement.",
     "在 GPU 编程中，不同线程块之间耗时的同步操作通常会成为整个并行算法的瓶颈，对效率提升构成显著挑战。",
     "body"),
    ("In basic CBS, it is observed that the low-level search of different CT nodes can be independently computed once the constraints are determined. It is beneficial to perform the low-level search of a CT node to a single thread block and only use the threads in the thread block for the calculation.",
     "在基础 CBS 中可以观察到，一旦约束确定，不同 CT 节点的低层搜索即可独立计算。因此，将一个 CT 节点的低层搜索交给单个线程块，并仅使用该线程块中的线程完成计算，是有利的。",
     "body"),
    ("Based on this idea, we propose the TCF to facilitate coordination between the high-level and low-level solvers with lightweight synchronous operations.",
     "基于这一思想，我们提出 TCF，以通过轻量级同步操作促进高层求解器与低层求解器之间的协调。",
     "body"),
    ("In the framework, a data structure, called task, is defined to encapsulate the information associated with solving an SAPF problem under specified constraints. As shown in Figs. 1 and 2, the task is composed of the task information and the planning context.",
     "在该框架中，定义了一种名为 task 的数据结构，用于封装在指定约束下求解 SAPF 问题所需的信息。如图 1 和图 2 所示，task 由任务信息和规划上下文组成。",
     "body"),
    ("The task information contains all information that both the high-level and low-level solvers need to access, such as task status, agent, constraints on the agent, corresponding CT node IDs, and resulting path. The planning context includes all data the low-level solver uses, which will be introduced in Section 5.3.",
     "任务信息包含高层和低层求解器都需要访问的所有信息，例如任务状态、智能体、施加于该智能体的约束、对应的 CT 节点 ID 以及结果路径。规划上下文包括低层求解器使用的全部数据，将在 5.3 节介绍。",
     "body"),
    ("There are four possible task statuses: IDLE, SCHEDULED, WORKING, and COMPLETED. IDLE means the task is idle; SCHEDULED means the task information has just been set but the planning context has not yet been initialized; WORKING means both the task information and the planning context have been initialized and the calculation has not finished; COMPLETED means the calculation has finished.",
     "任务可能有四种状态：IDLE、SCHEDULED、WORKING 和 COMPLETED。IDLE 表示任务空闲；SCHEDULED 表示任务信息刚刚设置，但规划上下文尚未初始化；WORKING 表示任务信息和规划上下文都已初始化，但计算尚未完成；COMPLETED 表示计算已经完成。",
     "body"),
    ("When a CT node is constructed in the high-level solver, it needs to resolve one SAPF problem on a non-root node or multiple SAPF problems on the root node. The information of an SAPF problem is encapsulated in a task, and multiple tasks collectively form a task list.",
     "当高层求解器构造一个 CT 节点时，它需要在非根节点上求解一个 SAPF 问题，或在根节点上求解多个 SAPF 问题。一个 SAPF 问题的信息被封装在一个 task 中，多个 task 共同组成一个任务列表。",
     "body"),
    ("When the low-level solver is executed, it concurrently computes the problems indicated by the tasks in the task list. Each task is assigned to a thread block, and the threads in the thread block cooperate to compute the resulting path of the task.",
     "低层求解器执行时，会并发计算任务列表中各 task 指示的问题。每个 task 被分配给一个线程块，线程块中的线程协作计算该 task 的结果路径。",
     "body"),
    ("When the tasks for the required paths in a CT node are completed, the low-level solver pauses even though other tasks are not finished. The resulting paths are filled into the corresponding CT node, and the growth of CT continues. After the finished tasks are reset for a new CT node, if possible, the low-level solver continues.",
     "当某个 CT 节点所需路径对应的 task 完成后，即使其他 task 尚未完成，低层求解器也会暂停。随后将结果路径填入对应的 CT 节点，并继续 CT 的生长。如果可能，已完成的 task 会被重置用于新的 CT 节点，低层求解器随后继续执行。",
     "body"),
    ("During the low-level search, the only explicit synchronous operations between different thread blocks are to check whether some other thread blocks have been completed. An alternative implementation, called MixCBS in the experiments, uses all thread blocks to solve one SAPF problem in one iteration, which involves heavy synchronous operations to complete the search.",
     "在低层搜索期间，不同线程块之间唯一显式的同步操作是检查其他线程块中是否已有部分完成。另一种实现方式，即实验中的 MixCBS，是在一次迭代中使用所有线程块求解一个 SAPF 问题，这需要繁重的同步操作才能完成搜索。",
     "body"),
    ("In contrast, our framework only needs lightweight synchronous operations between different thread blocks, which can greatly improve computational efficiency. The following subsections provide details on the two-level solvers adapted to the framework.",
     "相比之下，本文框架只需要不同线程块之间的轻量级同步操作，因此能够大幅提高计算效率。以下两个小节将详细介绍适配该框架的两层求解器。",
     "body"),
    ("Fig. 1. The data flow of GACBS. Let g and b represent the number of thread blocks in a thread grid and the number of threads in a thread block, respectively. Let n denote the number of agents. The IDs of list elements are formatted as #i.",
     "图 1。GACBS 的数据流。令 g 和 b 分别表示线程网格中的线程块数量和一个线程块中的线程数量。令 n 表示智能体数量。列表中元素的 ID 格式为 #i。",
     "body"),
    ("Fig. 2. A snapshot of the high-level solver of GACBS. The graph for the MAPF problem is shown on the left; the center part displays the constraint tree; the task list is shown on the right.",
     "图 2。GACBS 高层求解器的一个快照。左侧展示 MAPF 问题的图；中间部分展示 constraint tree；右侧展示任务列表。",
     "body"),
    ("5.2 High-level solver", "5.2 高层求解器", "heading"),
    ("The high-level solver calculates the optimal solution by gradually adding constraints during CT growth. We divide each CT node into one of two categories. A CT node is said to be incomplete if at least one path in the node has not finished computing; otherwise, it is said to be complete.",
     "高层求解器在 CT 生长过程中逐步添加约束，从而计算最优解。本文将每个 CT 节点分为两类：如果节点中至少有一条路径尚未完成计算，则称该 CT 节点为 incomplete；否则称为 complete。",
     "body"),
    ("The high-level solver of the GACBS algorithm can mainly be divided into five stages: Initialization, Allocation, Termination, Calculation, and Filling. During these stages, a heap data structure is utilized to maintain minimal-cost complete CT leaf nodes.",
     "GACBS 算法的高层求解器主要可分为五个阶段：Initialization、Allocation、Termination、Calculation 和 Filling。在这些阶段中，算法使用堆数据结构维护成本最小的 complete CT 叶节点。",
     "body"),
    ("The CT root node is built in the Initialization stage. During the process, a task list is created to calculate the path of each agent from its start node to the goal node without considering the existence of other agents. The low-level solver executes until all tasks are completed. The resulting paths of all tasks are extracted to form the CT root node.",
     "CT 根节点在 Initialization 阶段构建。在这一过程中，算法创建任务列表，用于在不考虑其他智能体存在的情况下，计算每个智能体从起点节点到目标节点的路径。低层求解器一直执行，直到所有 task 完成。随后提取所有 task 的结果路径，形成 CT 根节点。",
     "body"),
    ("The following four stages run iteratively. In the Allocation stage, the minimal-cost node is popped from the heap. If a conflict is detected in this node, two child nodes are created, each with a newly added constraint. The algorithm tries to allocate these two nodes to two idle tasks.",
     "接下来的四个阶段以迭代方式运行。在 Allocation 阶段，从堆中弹出成本最小的节点。如果在该节点中检测到冲突，则创建两个子节点，每个子节点新增一个约束。算法尝试将这两个节点分配给两个空闲 task。",
     "body"),
    ("If only one idle task exists, one node is assigned to the idle task and an auxiliary pointer buf is used to indicate the remaining node. When an idle task is found in subsequent execution, the node pointed to by buf is allocated with priority.",
     "如果只有一个空闲 task，则将一个节点分配给该空闲 task，并使用辅助指针 buf 指向剩余节点。当后续执行中发现空闲 task 时，buf 指向的节点会优先被分配。",
     "body"),
    ("The Allocation stage repeats until either the heap is empty or no idle tasks are present. In the Termination stage, the algorithm verifies the termination condition. Once the condition is met, the algorithm can terminate.",
     "Allocation 阶段会重复执行，直到堆为空或不存在空闲 task。在 Termination 阶段，算法验证终止条件；一旦满足该条件，算法即可终止。",
     "body"),
    ("In the Calculation stage, the GATSA algorithm is called to compute for the task until at least one task is completed, meaning that at least one SAPF problem is solved. In the Filling stage, the resulting path in the completed task fills the corresponding CT node, transforming an incomplete CT node into a completed CT node. After that, the CT node is pushed to the heap.",
     "在 Calculation 阶段，算法调用 GATSA 对 task 进行计算，直到至少一个 task 完成，也就是至少一个 SAPF 问题被求解。在 Filling 阶段，已完成 task 中的结果路径被填入对应 CT 节点，将 incomplete CT 节点转换为 completed CT 节点。之后，该 CT 节点被压入堆中。",
     "body"),
    ("The Calculation stage pauses once a task is completed and refills with another task in the next iteration, rather than completing all tasks at once. This mechanism effectively utilizes GPU computing resources, enabling all thread blocks to perform efficient calculations and avoid idle time during the Calculation stage.",
     "需要注意的是，Calculation 阶段在一个 task 完成后就会暂停，并在下一次迭代中填入另一个 task，而不是一次性完成所有 task。该机制能够有效利用 GPU 计算资源，使所有线程块在 Calculation 阶段高效计算并避免空闲时间。",
     "body"),
    ("Algorithm 2 presents the pseudocode of the high-level solver. Two hyperparameters, gDim and bDim, specify the number of thread blocks in a thread grid and the number of threads in a thread block.",
     "算法 2 给出了高层求解器的伪代码。两个超参数 gDim 和 bDim 分别指定线程网格中的线程块数量和一个线程块中的线程数量。",
     "body"),
    ("Algorithm 2. High-level solver: construct initialization tasks; run GATSA; build the root node; iteratively allocate CT nodes, check termination, run GATSA for calculation, fill completed task paths back into CT nodes, and push completed CT nodes into the heap.",
     "算法 2。高层求解器：构造初始化 task；运行 GATSA；构建根节点；随后迭代执行 CT 节点分配、终止检查、调用 GATSA 计算、将完成 task 的路径填回 CT 节点，并将 completed CT 节点压入堆。",
     "code"),
    ("In the Initialization stage, a task list is created for each agent in the agent set. For each task, the corresponding CT node ID is 0, the constraint set is empty, the task status is SCHEDULED, and the resulting path is empty. The low-level solver continues until all tasks are completed.",
     "在 Initialization 阶段，为智能体集合中的每个智能体创建一个 task。对每个 task，其对应的 CT 节点 ID 为 0，约束集合为空，任务状态为 SCHEDULED，结果路径为空。低层求解器持续执行，直到所有 task 完成。",
     "body"),
    ("The root node is constructed by gathering the resulting paths from the tasks and calculating the total cost, and then the root node is pushed to a heap. After that, the task list size is set to gDim with IDLE statuses. Matching the number of tasks to the number of thread blocks allows full utilization of all thread blocks while not requiring any task to wait for execution.",
     "通过收集 task 的结果路径并计算总成本来构造根节点，然后将根节点压入堆中。之后，将任务列表大小设置为 gDim，且所有 task 状态为 IDLE。使 task 数量与线程块数量一致，可以充分利用所有线程块，同时不需要任何 task 等待执行。",
     "body"),
    ("Algorithm 3 presents the pseudocode of the Allocation stage. The objective is to allocate as many CT nodes as feasible to tasks, maximizing the utilization of thread blocks during the subsequent Calculation stage to enhance overall efficiency.",
     "算法 3 给出了 Allocation 阶段的伪代码。该阶段的目标是尽可能将可行的 CT 节点分配给 task，以最大化后续 Calculation 阶段中线程块的利用率，从而提升整体效率。",
     "body"),
    ("If there is a CT node pointed to by buf, that node is processed first. Otherwise, the minimal-cost node is obtained from the heap. If the heap is empty, the Allocation stage ends. If the total cost of the node is greater than or equal to the total cost of the current best node with a feasible solution, no better solution can be obtained by continuing to use nodes in the heap; therefore, the heap is cleared and the Allocation stage stops.",
     "如果存在由 buf 指向的 CT 节点，则优先处理该节点；否则，从堆中取出成本最小的节点。如果堆为空，则 Allocation 阶段结束。如果该节点的总成本大于或等于当前具有可行解的 best node 的总成本，则继续使用堆中的节点无法得到更优解；因此清空堆并停止 Allocation 阶段。",
     "body"),
    ("The earliest conflict time step and conflict type of the top node are obtained. The conflict type can be either vertex conflict or edge conflict. If no conflict is detected, the top node is used to update the best node and the algorithm continues to find another node for allocation.",
     "随后获取 top node 的最早冲突时间步和冲突类型。冲突类型可以是顶点冲突或边冲突。如果未检测到冲突，则用 top node 更新 best node，算法继续寻找另一个节点进行分配。",
     "body"),
    ("If a conflict is detected, one conflict is obtained according to the earliest conflict time and type, and this conflict is used to generate two child nodes. One child node is allocated to the idle task in the current iteration, and the other is pointed to by buf for priority allocation in the next iteration if an idle task exists.",
     "如果检测到冲突，则根据最早冲突时间和冲突类型获得其中一个冲突，并用该冲突生成两个子节点。一个子节点在当前迭代中分配给空闲 task，另一个由 buf 指向；如果下一次迭代存在空闲 task，则该节点会被优先分配。",
     "body"),
    ("The remaining stages in Algorithm 2 are as follows. In Termination, a check determines whether all tasks are idle. If yes, the paths in best_node are returned. In Calculation, the low-level solver is called to calculate paths for tasks until at least one task is completed. In Filling, completed tasks are extracted; their paths update the corresponding CT nodes, those nodes are pushed to the heap, and task status is set to IDLE.",
     "算法 2 的其余阶段如下。在 Termination 阶段，检查所有 task 是否都为空闲；若是，则返回 best_node 中的路径。在 Calculation 阶段，调用低层求解器为任务列表中的 task 计算路径，直到至少一个 task 完成。在 Filling 阶段，提取已完成 task；用其结果路径更新对应 CT 节点，将该 CT 节点加入堆，并把 task 状态设为 IDLE。",
     "body"),
    ("Several functions in Algorithms 2 and 3 can execute concurrently, including conflict checking, retrieving conflicts, termination checks, task status searches, child-node construction, and GATSA. Conflict checking uses two-level parallelism with a conflict avoidance table (CAT).",
     "算法 2 和算法 3 中若干函数可以并发执行，包括冲突检查、获取冲突、终止检查、任务状态搜索、子节点构造和 GATSA。冲突检查使用基于 conflict avoidance table (CAT) 的两级并行机制。",
     "body"),
    ("5.3 Low-level solver", "5.3 低层求解器", "heading"),
    ("GATSA, the low-level solver of GACBS, is a parallel extension of GA* that addresses the challenges of solving SAPF problems under constraints. Unlike GA*, GATSA considers constraints and collaborates with the high-level solver through the TCF; therefore GATSA can efficiently explore the search space and find the optimal solution under constraints.",
     "GATSA 是 GACBS 的低层求解器，是 GA* 的并行扩展，用于应对在约束下求解 SAPF 问题的挑战。与 GA* 不同，GATSA 考虑约束，并通过 TCF 与高层求解器协作；因此，GATSA 能够高效探索搜索空间，并在约束下找到最优解。",
     "body"),
    ("To address GPU memory bottlenecks, the compact operation is introduced to enhance GATSA performance by minimizing memory usage. In GATSA, each task is assigned to a thread block, and different thread blocks only require lightweight synchronization.",
     "为解决 GPU 内存瓶颈，本文引入 Compact 操作，通过最小化内存使用来提升 GATSA 性能。在 GATSA 中，每个 task 被分配给一个线程块，不同线程块之间只需要轻量级同步。",
     "body"),
    ("GATSA is called either in the Initialized stage or in the Calculation stage of the high-level solver. In the Initialized stage, GATSA continues until all tasks are completed; in the Calculation stage, the solver pauses once at least one task has been completed. Hence, GATSA must adopt different strategies in different stages.",
     "GATSA 会在高层求解器的 Initialized 阶段或 Calculation 阶段被调用。在 Initialized 阶段，GATSA 会持续运行直到所有 task 完成；而在 Calculation 阶段，只要至少一个 task 完成，求解器就会暂停。因此，GATSA 需要在不同阶段采用不同策略。",
     "body"),
    ("In GATSA, each node has a state denoted as (t, v), where t is the time step and v is the vertex at which the node is located. Every node has a cost value, a heuristic value, and an evaluation value as in the basic A* algorithm, where the evaluation value is the sum of the cost value and the heuristic value.",
     "在 GATSA 中，每个节点都有一个状态，记为 (t, v)，其中 t 是时间步，v 是该节点所在的顶点。与基础 A* 算法一样，每个节点都有成本值、启发式值和评价值，其中评价值为成本值与启发式值之和。",
     "body"),
    ("An iteration for generating new nodes in GATSA mainly consists of Extract, Expand, Deduplicate, Compact, and PushBack operations, all of which can be implemented efficiently in parallel. Multiple heaps maintain nodes with minimal evaluation values, and multiple hash tables are used for deduplication.",
     "GATSA 中生成新节点的一次迭代主要包括 Extract、Expand、Deduplicate、Compact 和 PushBack 操作，这些操作均可高效并行实现。多个堆用于维护评价值最小的节点，多个哈希表用于去重。",
     "body"),
    ("The number of heaps equals the number of threads in a thread block, denoted as bDim. To avoid dynamic memory allocation and reduce memory usage, each thread block keeps a node array so that indices in the node array can represent nodes in the heap and hash table.",
     "堆的数量等于一个线程块中的线程数，记为 bDim。为避免动态内存分配并减少内存使用，每个线程块维护一个节点数组，从而可用节点数组中的索引表示堆和哈希表中的节点。",
     "body"),
    ("At the beginning of an iteration, a thread pops the node with the smallest evaluation value from a heap and then collects the valid neighbors of the popped node. A valid neighbor is a node in the neighbor set that satisfies all vertex and edge constraints.",
     "在一次迭代开始时，一个线程从某个堆中弹出评价值最小的节点，然后收集该弹出节点的有效邻居。有效邻居是邻居集合中满足所有顶点约束和边约束的节点。",
     "body"),
    ("For a node with state (t, v), its neighbor set is defined as nodes with state (t + 1, v') where v' belongs to N(v). The node array is updated by adding all valid neighbors through a prefix-sum-based placement procedure.",
     "对于状态为 (t, v) 的节点，其邻居集合定义为状态为 (t + 1, v') 的节点，其中 v' 属于 N(v)。节点数组通过基于前缀和的放置过程加入所有有效邻居并完成更新。",
     "body"),
    ("To prevent repeatedly expanding nodes with the same state, the Deduplicate operation removes duplicate nodes. GATSA employs parallel hashing with replacement (PHR) to determine whether a node with the same state already exists.",
     "为防止反复扩展状态相同的节点，Deduplicate 操作用于移除重复节点。GATSA 采用 parallel hashing with replacement (PHR) 判断是否已存在状态相同的节点。",
     "body"),
    ("The hash function is hashi(t, v) = (c0_i * t + c1_i * p(v)) mod hash_size, where hash_size is a prime number for the size of the hash table, p(v) maps a vertex to an integer, and c0_i and c1_i are randomly generated integers.",
     "哈希函数为 hashi(t, v) = (c0_i * t + c1_i * p(v)) mod hash_size，其中 hash_size 是作为哈希表大小的素数，p(v) 将顶点映射为整数，c0_i 和 c1_i 是随机生成的整数。",
     "body"),
    ("PHR does not guarantee detection of all duplicate nodes. However, these nodes do not compromise optimality, since duplicate nodes only introduce a small amount of redundant operations and no non-duplicate nodes are deleted, ensuring that no feasible solutions are missed.",
     "PHR 并不保证检测出所有重复节点。然而，这些节点不会破坏算法的最优性，因为重复节点只会引入少量冗余操作，而非重复节点不会被删除，从而保证不会遗漏可行解。",
     "body"),
    ("In the Compact operation, duplicated nodes are removed from the node array. Unlike the implementation of GA*, where nodes marked as duplicated remain in the array, this approach provides better utilization of memory resources.",
     "在 Compact 操作中，重复节点会从节点数组中移除。与 GA* 中将标记为重复的节点仍保留在数组中的实现不同，本文方法能够更好地利用内存资源。",
     "body"),
    ("After compaction, remaining nodes are reinserted into the hash table using PHR. In the PushBack operation, the evaluation value of the remaining nodes is calculated and the nodes are pushed into the heaps. The node at index i is pushed to the heap indexed by i mod bDim, which helps balance workloads among threads.",
     "压缩之后，剩余节点通过 PHR 重新插入哈希表。在 PushBack 操作中，算法计算剩余节点的评价值并将其压入堆。索引为 i 的节点被压入索引为 i mod bDim 的堆中，这有助于平衡不同线程之间的工作负载。",
     "body"),
    ("Algorithm 4 presents the pseudocode of GATSA. The flag variable indicates which stage of the high-level solver invokes GATSA: 1 for Initialization and 0 for Calculation. When flag is 1, the algorithm terminates only after all tasks are completed; when flag is 0, it pauses once at least one task is completed.",
     "算法 4 给出了 GATSA 的伪代码。flag 变量表示高层求解器的哪个阶段调用 GATSA：1 表示 Initialization 阶段，0 表示 Calculation 阶段。当 flag 为 1 时，算法只有在所有 task 完成后才终止；当 flag 为 0 时，只要至少一个 task 完成就暂停。",
     "body"),
    ("The task is assigned to a thread block using round-robin scheduling. The planning context includes the node array, heaps, hash table, and the current minimal-cost node that satisfies the goal-reaching condition.",
     "task 通过轮转调度分配给线程块。规划上下文包括节点数组、堆、哈希表，以及当前满足到达目标条件的最小成本节点。",
     "body"),
    ("The goal-reaching condition is that the node's location is at the goal vertex, and no vertex constraint exists at the goal vertex whose time step is later than the node's time step. If the task is not initialized, the planning context is initialized and the start node is created based on the agent information.",
     "到达目标条件是：节点位置位于目标顶点，并且目标顶点上不存在时间步晚于该节点时间步的顶点约束。如果 task 尚未初始化，则初始化规划上下文，并根据智能体信息创建起始节点。",
     "body"),
    ("Algorithm 4. Low-level solver GATSA: assign tasks to thread blocks; initialize context when needed; repeatedly pop heap tops, update the best goal-reaching node, terminate or pause when the optimality condition is met, and otherwise perform Expand, Deduplicate, Compact, and PushBack.",
     "算法 4。低层求解器 GATSA：将 task 分配给线程块；在需要时初始化上下文；反复弹出堆顶、更新最佳到达目标节点；当满足最优性条件时终止或暂停；否则执行 Expand、Deduplicate、Compact 和 PushBack。",
     "code"),
    ("The search iterates until all heaps are empty. At the beginning of an iteration, Extract obtains the node with minimal evaluation value from each heap and stores the nodes in top_nodes. The algorithm collects nodes in top_nodes that satisfy the goal-reaching condition and updates the best node by parallel reduction.",
     "搜索会持续迭代，直到所有堆为空。在一次迭代开始时，Extract 从每个堆中获取评价值最小的节点并将其存储到 top_nodes 中。算法收集 top_nodes 中满足到达目标条件的节点，并通过并行归约更新最佳节点。",
     "body"),
    ("If the best node exists and the evaluation values of all nodes in top_nodes are not smaller than the time step of the best node, no better solution can exist. The path is constructed according to the best node and the task state is set to COMPLETED.",
     "如果最佳节点存在，且 top_nodes 中所有节点的评价值都不小于该最佳节点的时间步，则不存在更优解。此时依据最佳节点构造路径，并将 task 状态设为 COMPLETED。",
     "body"),
    ("If flag is 1, the thread block breaks the loop and continues to compute the next task; otherwise, it pauses. If a thread block detects that at least one task has completed and flag is 0, it pauses. The planning context can be reused when the low-level solver restarts.",
     "如果 flag 为 1，则线程块跳出循环并继续计算下一个 task；否则线程块暂停。如果某线程块检测到至少一个 task 已完成且 flag 为 0，它也会暂停。低层求解器重启时可以复用规划上下文。",
     "body"),
    ("6 Theoretical analysis", "6 理论分析", "heading"),
    ("Lemma 1. The optimal solution is found when the condition in Line 19 of Algorithm 4 is met: the time step of the current minimal-cost goal-reaching node is less than or equal to the evaluation value of the heap-top node in all heaps, assuming the heuristic function is admissible and satisfies consistency.",
     "引理 1。若启发式函数可采纳且满足一致性假设，当算法 4 第 19 行的条件满足时，即当前最小成本到达目标节点的时间步小于或等于所有堆中堆顶节点的评价值时，即可找到最优解。",
     "body"),
    ("Proof. The best-node variable is not null, indicating that it is a valid solution and the best solution among all nodes in the previous iteration. If the heuristic function satisfies consistency, the evaluation value of a newly expanded node is guaranteed to be greater than or equal to that of the original nodes. Therefore, the minimal evaluation value of heap-top nodes never decreases.",
     "证明。best-node 变量非空，说明它是一个有效解，并且是上一轮迭代中所有节点中的最优解。如果启发式函数满足一致性，则新扩展节点的评价值必然大于或等于原节点的评价值。因此，每次迭代中堆顶节点的最小评价值不会下降。",
     "body"),
    ("In addition, admissibility means that the evaluation of each node is a lower bound on the actual minimal cost to the goal. If the minimal evaluation value of the current heap-top nodes is already greater than or equal to the cost of the best node, then continuing expansion cannot yield a solution with smaller cost. Thus, terminating at this condition does not affect optimality.",
     "此外，可采纳性意味着每个节点的评价值都是到达目标的实际最小成本的下界。如果当前堆顶节点的最小评价值已经大于或等于最佳节点的成本，则继续扩展也不会得到成本更小的解。因此，在该条件下终止不会影响最优性。",
     "body"),
    ("Theorem 1. GATSA is optimal and complete if the heuristic function is admissible and satisfies consistency.",
     "定理 1。如果启发式函数可采纳且满足一致性，则 GATSA 是最优且完备的。",
     "body"),
    ("Proof. By Lemma 1, the solution computed by GATSA must be optimal. If a valid solution exists, the nodes of the valid path can be expanded iteratively, and the solution can be found when the last node of the path is popped from one of the heaps. Therefore, GATSA is complete.",
     "证明。根据引理 1，GATSA 计算出的解必定是最优解。因此，GATSA 具有最优性。如果存在有效解，则该有效路径上的节点能够被迭代扩展；当路径最后一个节点从某个堆中弹出时，即可找到该解。因此，GATSA 是完备的。",
     "body"),
    ("Theorem 2. GACBS is optimal and complete if the heuristic function in the low-level search is admissible and satisfies consistency.",
     "定理 2。如果低层搜索中的启发式函数可采纳且满足一致性，则 GACBS 是最优且完备的。",
     "body"),
    ("Proof. In the high-level solver of GACBS, the minimal-cost CT node in the heap is iteratively popped and assigned a task. For low-level solvers, the optimal solution is obtained when the task is completed, which means that in a complete CT node, each agent's path is the shortest path under its constraints. Consequently, the total cost of each complete CT node is minimal under the constraints.",
     "证明。在 GACBS 的高层求解器中，堆中成本最小的 CT 节点会被迭代弹出并分配 task。对低层求解器而言，当 task 完成时即可得到最优解，这意味着在 complete CT 节点中，每个智能体的路径都是其约束下的最短路径。因此，每个 complete CT 节点在对应约束下的总成本是最小的。",
     "body"),
    ("In the CT, the cost of a child node must be greater than or equal to the cost of its parent node because the constraints of the parent node are a proper subset of the constraints of the child node. When the popped node's cost is greater than or equal to the current optimal solution, no superior solution can be found by further seeking nodes in the heap or growing the CT.",
     "在 CT 中，子节点的成本必须大于或等于父节点的成本，因为父节点的约束集合是子节点约束集合的真子集。当从堆中弹出的节点成本大于或等于当前最优解时，继续在堆中寻找节点或继续生长 CT 都无法得到更优解。",
     "body"),
    ("The CT construction in GACBS is similar to basic CBS. The only difference is the node expansion order, which does not affect completeness. If a valid solution exists, it must satisfy the empty constraint set at the CT root; moreover, if a solution satisfies the constraints of a CT node, at least one child node of that node can also accept this solution. Therefore, GACBS is complete.",
     "GACBS 中 CT 的构造方式与基础 CBS 类似。唯一差别在于节点扩展顺序，而这不会影响完备性。如果存在有效解，它必然满足 CT 根节点处的空约束集合；此外，如果某个解满足 CT 中某节点的约束，则该节点至少有一个子节点也能够接受该解。因此，GACBS 是完备的。",
     "body"),
    ("7 Experiments", "7 实验", "heading"),
    ("7.1 Experimental setup", "7.1 实验设置", "heading"),
    ("This section empirically examines the performance of GACBS on 4-neighbor grid maps. From the MAPF benchmark, three grid maps are selected with small, medium, and large sizes: maze-32-32-2, Paris_1_256, and w_woundedcoast, labeled M1 through M3.",
     "本节在 4 邻接网格图上实证考察 GACBS 的性能。本文从 MAPF benchmark 中选择三种规模分别为小、中、大的网格图：maze-32-32-2、Paris_1_256 和 w_woundedcoast，并将其标记为 M1 至 M3。",
     "body"),
    ("We use 25 random instances for each map and each agent number. In each instance, the start point and goal point are randomly selected for each agent, ensuring that all start points and goal points are in distinct locations.",
     "对每张地图和每个智能体数量，本文使用 25 个随机实例。在每个实例中，为每个智能体随机选择起点和目标点，并确保所有起点和目标点位于不同位置。",
     "body"),
    ("All experiments were performed on a computer with an NVIDIA GeForce RTX 4080 with 16 GB of memory, an Intel i7-12700F CPU with 2.10 GHz, and 16 GB of RAM. The code is publicly available at https://github.com/tangmingkai/GACBS.",
     "所有实验均在一台配备 NVIDIA GeForce RTX 4080（16 GB 显存）、Intel i7-12700F CPU（2.10 GHz）和 16 GB RAM 的计算机上进行。代码公开发布于 https://github.com/tangmingkai/GACBS。",
     "body"),
    ("Five algorithms are employed in the experiments: CPUCBS, MixCBS, GACBS, GACBS-NC, and NRFSAT.",
     "实验中使用五种算法：CPUCBS、MixCBS、GACBS、GACBS-NC 和 NRFSAT。",
     "body"),
    ("CPUCBS is the conflict-based search algorithm implemented sequentially on the CPU. MixCBS is a CBS variant with a sequential high-level solver and a parallel low-level solver; it serves as an ablation baseline to isolate the performance contributions of the TCF. GACBS is the proposed method using GATSA as the low-level solver. GACBS-NC is GACBS without the Compact operation. NRFSAT is a current SOTA algorithm based on SAT.",
     "CPUCBS 是在 CPU 上顺序实现的 conflict-based search 算法。MixCBS 是一种 CBS 变体，采用顺序高层求解器和并行低层求解器；它作为消融基线，用于隔离 TCF 的性能贡献。GACBS 是本文提出的方法，使用 GATSA 作为低层求解器。GACBS-NC 是不采用 Compact 操作的 GACBS。NRFSAT 是当前基于 SAT 的 SOTA 算法。",
     "body"),
    ("An instance is considered successful for an algorithm if the algorithm can solve it in 60 seconds without memory overflow. We employ success rate and successful average running time (SART) as metrics, where SART is the average running time over instances that all compared algorithms can solve.",
     "如果某算法能够在 60 秒内求解一个实例且不发生内存溢出，则认为该算法在该实例上成功。本文采用成功率和 successful average running time (SART) 作为指标，其中 SART 是所有被比较算法都能求解的实例上的平均运行时间。",
     "body"),
    ("Compared with average running time over all instances, SART can accurately show the speedup ratio without smoothing by unsuccessful instances. In the low-level solver of GACBS, memory for the node array and heap is uniformly split for each thread block. In MixCBS, all thread blocks share the whole node array and heap memory is split uniformly for each thread. The kernel configuration sets k = 3, gDim = 8, and bDim = 512.",
     "与所有实例上的平均运行时间相比，SART 能够更准确地显示算法加速比，而不会受到失败实例的平滑影响。在 GACBS 的低层求解器中，节点数组和堆的内存为每个线程块均匀划分。在 MixCBS 中，所有线程块共享整个节点数组，堆内存则为每个线程均匀划分。kernel 配置设定 k = 3、gDim = 8、bDim = 512。",
     "body"),
    ("7.2 Results and discussions", "7.2 结果与讨论", "heading"),
    ("7.2.1 Acceleration of GPU relative to CPU", "7.2.1 GPU 相对于 CPU 的加速", "heading"),
    ("We evaluate the acceleration of the GPU relative to the CPU on instances with various agent numbers on three grid maps. Fig. 3 shows the success rate and SART with successful instance numbers for CPUCBS, MixCBS, and GACBS on different maps.",
     "本文在三张网格地图上、针对不同智能体数量的实例，评估 GPU 相对于 CPU 的加速效果。图 3 展示了 CPUCBS、MixCBS 和 GACBS 在不同地图上的成功率，以及带有成功实例数的 SART。",
     "body"),
    ("The experimental results demonstrate that GACBS and MixCBS significantly outperform CPUCBS in most cases because they use multiple GPU threads to compute high-complexity processes concurrently.",
     "实验结果表明，在大多数情况下，GACBS 和 MixCBS 显著优于 CPUCBS，因为它们利用 GPU 的多个线程并发计算高复杂度过程。",
     "body"),
    ("Specifically, for instances with 28 agents in M2, the speedup ratio of GACBS over CPUCBS reaches more than 46, while another reported speedup ratio is about 18. For instances with 19 agents in M3, the success rate of CPUCBS drops to 0%, while MixCBS and GACBS reach 80% and 84%, respectively.",
     "具体而言，在 M2 中智能体数量为 28 的实例上，GACBS 相对于 CPUCBS 的加速比超过 46，而文中另一个报告的加速比约为 18。在 M3 中智能体数量为 19 的实例上，CPUCBS 的成功率降至 0%，而 MixCBS 和 GACBS 的成功率分别为 80% 和 84%。",
     "body"),
    ("However, when the agent number and map size are small, such as one agent in M1, CPUCBS can outperform MixCBS and GACBS because GPU acceleration cannot offset the overhead of kernel launch and synchronous operations in this case.",
     "然而，当智能体数量和地图规模都较小时，例如 M1 中只有 1 个智能体时，CPUCBS 可能优于 MixCBS 和 GACBS，因为此时 GPU 加速无法抵消 kernel 启动和同步操作的开销。",
     "body"),
    ("7.2.2 Acceleration of TCF", "7.2.2 TCF 的加速效果", "heading"),
    ("As illustrated in Fig. 3, on M1-M3, when the number of agents is large, GACBS outperforms MixCBS because GACBS adopts the TCF, which only needs lightweight synchronous operations. In contrast, MixCBS requires heavy synchronous operations between different thread blocks in the low-level search.",
     "如图 3 所示，在 M1 至 M3 上，当智能体数量较大时，GACBS 优于 MixCBS，因为 GACBS 采用 TCF，只需要轻量级同步操作。相比之下，MixCBS 在低层搜索中需要不同线程块之间进行繁重的同步操作。",
     "body"),
    ("When the agent number is 7 in M1, the speedup ratio of GACBS over MixCBS is nearly 3.5. However, when the agent number is small, the performance of GACBS is slightly worse than MixCBS, because the total number of CT nodes is likely small and GACBS cannot fully utilize all thread blocks, whereas MixCBS can.",
     "当 M1 中智能体数量为 7 时，GACBS 相对于 MixCBS 的加速比接近 3.5。然而，当智能体数量较小时，GACBS 的性能略低于 MixCBS，因为此时 CT 节点总数可能较少，GACBS 无法充分利用所有线程块，而 MixCBS 可以做到这一点。",
     "body"),
    ("7.2.3 Memory optimization", "7.2.3 内存优化", "heading"),
    ("GATSA uses the Compact operation to reduce memory usage by deleting duplicate elements in the node array in parallel. This subsection evaluates its impact by comparing GACBS-NC and GACBS. The time limit for determining an unsuccessful instance is expanded to 300 seconds to reduce its impact, while the memory limit remains 16 GB.",
     "GATSA 使用 Compact 操作，通过并行删除节点数组中的重复元素来减少内存使用。本小节通过比较 GACBS-NC 和 GACBS 来评估该操作的影响。为降低时间限制对实验的影响，判定失败实例的时间限制扩展至 300 秒，而内存限制仍为 16 GB。",
     "body"),
    ("The results indicate that GACBS-NC experiences multiple memory-overflow instances for each agent number. When the agent number is 19, the number of overflowed instances exceeds half of all instances. With the Compact operation, no overflow occurs in GACBS.",
     "结果表明，对于每个智能体数量，GACBS-NC 都出现多个内存溢出实例。当智能体数量为 19 时，溢出的实例数量超过总实例数的一半。而采用 Compact 操作后，GACBS 没有发生任何溢出。",
     "body"),
    ("Furthermore, the low-level node number of GACBS-NC is about 4.8 times larger than that of GACBS. Therefore, the Compact operation can significantly reduce memory usage and increase the success rate of GACBS.",
     "此外，GACBS-NC 的低层节点数量约为 GACBS 的 4.8 倍。因此，Compact 操作能够显著减少内存使用，并提高 GACBS 的成功率。",
     "body"),
    ("Table 1. Evaluation of memory optimization: columns include agent number, successfully solved instances, memory-overflow instances, and average low-level node number per task for GACBS-NC and GACBS.",
     "表 1。内存优化评估：列包括智能体数量、成功求解实例数、内存溢出实例数，以及 GACBS-NC 和 GACBS 的每个 task 平均低层节点数量。",
     "body"),
    ("Table 1 data: #A/#SI/#MI(GACBS-NC)/#MI(GACBS)/ALT x 10^4(GACBS-NC)/ALT x 10^4(GACBS): 4/23/2/0/377.8/80.0; 7/22/2/0/430.6/89.6; 10/20/4/0/392.4/87.3; 13/17/8/0/407.2/88.7; 16/17/8/0/416.3/85.9; 19/10/15/0/531.1/98.9.",
     "表 1 数据：#A/#SI/#MI(GACBS-NC)/#MI(GACBS)/ALT x 10^4(GACBS-NC)/ALT x 10^4(GACBS)：4/23/2/0/377.8/80.0；7/22/2/0/430.6/89.6；10/20/4/0/392.4/87.3；13/17/8/0/407.2/88.7；16/17/8/0/416.3/85.9；19/10/15/0/531.1/98.9。",
     "code"),
    ("7.2.4 Comparing with the SOTA algorithm", "7.2.4 与 SOTA 算法比较", "heading"),
    ("The reduction-based method is a large category of MAPF solvers, distinct from CBS. It reduces the MAPF problem to another classic problem and uses an advanced solver for that classic problem to find the solution.",
     "基于规约的方法是 MAPF 求解器的一大类，与 CBS 不同。该方法将 MAPF 问题规约为另一种经典问题，并利用该经典问题的先进求解器寻找解。",
     "body"),
    ("This subsection compares GACBS with NRFSAT, a current SOTA reduction-based method based on SAT. NRFSAT shares the same theoretical guarantees of optimality and completeness as GACBS, providing essential performance bounds for the MAPF problem.",
     "本小节将 GACBS 与 NRFSAT 进行比较。NRFSAT 是当前一种基于 SAT 的 SOTA 规约方法。NRFSAT 与 GACBS 具有相同的最优性和完备性理论保证，为 MAPF 问题提供必要的性能边界。",
     "body"),
    ("Fig. 4 displays SART, successful instance number, and success rate of GACBS and NRFSAT on M2. In terms of SART, GACBS significantly outperforms NRFSAT, and the gap becomes more significant as agent number increases. When the agent number is 28, the speedup ratio of GACBS to NRFSAT is approximately 8.",
     "图 4 展示了 GACBS 和 NRFSAT 在 M2 上的 SART、成功实例数和成功率。就 SART 而言，GACBS 显著优于 NRFSAT，并且随着智能体数量增加，差距更加明显。当智能体数量为 28 时，GACBS 相对于 NRFSAT 的加速比约为 8。",
     "body"),
    ("This is due to the long path length in M2: GACBS can efficiently compute the shortest path for each agent using the GPU, whereas NRFSAT must solve SAT with a larger number of decision variables. However, in some specific instances, GACBS generates many high-level nodes, resulting in a slightly lower success rate than NRFSAT. This can be optimized using symmetry-breaking techniques.",
     "这是因为 M2 中路径长度较长：GACBS 能够使用 GPU 高效计算每个智能体的最短路径，而 NRFSAT 需要在更多决策变量下求解 SAT。然而，在某些特定实例中，GACBS 会生成大量高层节点，导致成功率略低于 NRFSAT。这可以通过采用 symmetry-breaking 技术进行优化。",
     "body"),
    ("Fig. 4. The success rate and successful average running time with successful instance numbers of GACBS and NRFSAT on M2.",
     "图 4。GACBS 和 NRFSAT 在 M2 上的成功率，以及带有成功实例数的 successful average running time。",
     "body"),
    ("7.2.5 Acceleration of components", "7.2.5 组件加速效果", "heading"),
    ("This subsection evaluates acceleration of several components within CPUCBS. CPUCBS computation can be divided into three components: determining the path of the CT root node, searching for the earliest conflict in a CT node, and determining the shortest path for a specific agent with a new constraint set when constructing new CT nodes. These correspond to C1, C2, and C3.",
     "本小节评估 CPUCBS 中若干组件的加速效果。CPUCBS 的计算可分为三个组件：确定 CT 根节点的路径、在 CT 节点路径中搜索最早冲突，以及在构造新 CT 节点时，在新约束集合下为特定智能体确定最短路径。这三个组件分别记为 C1、C2 和 C3。",
     "body"),
    ("The experiment assesses acceleration of C1, C2, and C3 between CPUCBS and GACBS. Running time and speedup ratio for the three parts, as well as overall performance, are evaluated on instances successfully solved by both algorithms.",
     "该实验评估 CPUCBS 与 GACBS 在 C1、C2 和 C3 上的加速效果。三个部分的运行时间和加速比，以及整体性能，都在两个算法均能成功求解的实例上进行评估。",
     "body"),
    ("The results show that in all experimental settings, all three parts gain acceleration by using the GPU. C1 and C3 account for most of the overall running time. GPU use in GACBS notably decreases the running time of Part 1 and Part 3, and this acceleration substantially improves the overall running time.",
     "结果显示，在所有实验设置中，三个部分都通过使用 GPU 获得了加速。C1 和 C3 占据算法整体运行时间的大部分。GACBS 中使用 GPU 显著降低了第 1 部分和第 3 部分的运行时间，而这两部分的加速显著改善了整体运行时间。",
     "body"),
    ("Table 2. Running time and speedup ratio: the table reports CPUCBS time divided by GACBS time for C1, C2, C3, and SART under different maps and agent numbers.",
     "表 2。运行时间和加速比：该表报告了不同地图和智能体数量下，C1、C2、C3 和 SART 的 CPUCBS 运行时间 / GACBS 运行时间及加速比。",
     "body"),
    ("Table 2 data: M1 #A=7 #SI=25 C1 0.10/0.01=10.00 C2 8.01/2.39=3.35 C3 3.47/0.09=38.56 SART 3.58/0.13=27.54; M1 #A=10 #SI=14 C1 0.11/0.01=11.00 C2 9.51/7.68=1.24 C3 3.15/0.25=12.60 SART 3.28/0.32=10.25; M1 #A=13 #SI=6 C1 0.13/0.01=13.00 C2 16.05/6.14=2.61 C3 3.28/0.21=15.62 SART 3.44/0.28=12.29.",
     "表 2 数据：M1 #A=7 #SI=25 C1 0.10/0.01=10.00 C2 8.01/2.39=3.35 C3 3.47/0.09=38.56 SART 3.58/0.13=27.54；M1 #A=10 #SI=14 C1 0.11/0.01=11.00 C2 9.51/7.68=1.24 C3 3.15/0.25=12.60 SART 3.28/0.32=10.25；M1 #A=13 #SI=6 C1 0.13/0.01=13.00 C2 16.05/6.14=2.61 C3 3.28/0.21=15.62 SART 3.44/0.28=12.29。",
     "code"),
    ("Table 2 data continued: M2 #A=7 #SI=24 C1 2.67/0.15=17.80 C2 0.97/0.17=5.71 C3 0.27/0.01=27.00 SART 2.94/0.18=16.33; M2 #A=10 #SI=24 C1 3.01/0.17=17.71 C2 1.61/0.22=7.32 C3 0.33/0.02=16.50 SART 3.34/0.21=15.90; M2 #A=13 #SI=23 C1 3.29/0.18=18.28 C2 3.57/0.31=11.52 C3 3.99/0.09=44.33 SART 7.28/0.29=25.10.",
     "表 2 数据续：M2 #A=7 #SI=24 C1 2.67/0.15=17.80 C2 0.97/0.17=5.71 C3 0.27/0.01=27.00 SART 2.94/0.18=16.33；M2 #A=10 #SI=24 C1 3.01/0.17=17.71 C2 1.61/0.22=7.32 C3 0.33/0.02=16.50 SART 3.34/0.21=15.90；M2 #A=13 #SI=23 C1 3.29/0.18=18.28 C2 3.57/0.31=11.52 C3 3.99/0.09=44.33 SART 7.28/0.29=25.10。",
     "code"),
    ("Table 2 data continued: M3 #A=7 #SI=21 C1 20.87/0.79=26.42 C2 3.70/0.56=6.61 C3 11.1/0.37=30.00 SART 31.98/1.19=26.87; M3 #A=10 #SI=9 C1 23.60/0.78=30.26 C2 6.88/0.67=10.27 C3 12.37/0.39=31.72 SART 35.97/1.20=29.98; M3 #A=13 #SI=3 C1 28.76/0.93=30.92 C2 13.64/0.63=21.65 C3 17.53/0.56=31.30 SART 46.31/1.53=30.27.",
     "表 2 数据续：M3 #A=7 #SI=21 C1 20.87/0.79=26.42 C2 3.70/0.56=6.61 C3 11.1/0.37=30.00 SART 31.98/1.19=26.87；M3 #A=10 #SI=9 C1 23.60/0.78=30.26 C2 6.88/0.67=10.27 C3 12.37/0.39=31.72 SART 35.97/1.20=29.98；M3 #A=13 #SI=3 C1 28.76/0.93=30.92 C2 13.64/0.63=21.65 C3 17.53/0.56=31.30 SART 46.31/1.53=30.27。",
     "code"),
    ("8 Conclusions", "8 结论", "heading"),
    ("In this paper, we investigated the use of GPU computational capacity to solve the MAPF problem. We presented GACBS, a GPU-accelerated parallel two-level algorithm designed to significantly reduce computation time for solving the multi-agent pathfinding problem.",
     "本文研究了利用 GPU 计算能力求解 MAPF 问题的方法。我们提出 GACBS，这是一种 GPU 加速的并行两层算法，旨在显著减少求解 multi-agent pathfinding 问题所需的计算时间。",
     "body"),
    ("We proposed the task coordination framework to facilitate collaboration between the high-level and low-level solvers with merely lightweight synchronization operations. We also introduced GATSA as the low-level solver for GACBS, enabling efficient parallel processing for the SAPF problem under constraints.",
     "我们提出 task coordination framework，仅通过轻量级同步操作促进高层和低层求解器之间的协作。我们还引入 GATSA 作为 GACBS 的低层求解器，使其能够对约束下的 SAPF 问题进行高效并行处理。",
     "body"),
    ("Experiments on three graphs with varying scales demonstrated that GACBS significantly accelerates conflict-based search on the CPU, achieving a speedup ratio of over 46 in specific scenarios. Furthermore, GACBS outperforms the SOTA reduction-based method for MAPF, achieving a speedup ratio of up to 8.",
     "在三种不同规模图上的实验表明，GACBS 能够显著加速 CPU 上的 conflict-based search，并在特定场景中实现超过 46 的加速比。此外，GACBS 优于 MAPF 问题的 SOTA 规约方法，最高加速比达到 8。",
     "body"),
    ("While GACBS demonstrates the first successful GPU parallelization of CBS, it primarily speeds up existing computation and has not yet integrated new techniques that reduce search complexity. Future work will combine CPU-based CBS optimizations with GPU parallelization to decrease search complexity and address memory limitations.",
     "尽管 GACBS 展示了 CBS 首次成功的 GPU 并行化，但它主要加速的是现有计算过程，尚未集成用于降低搜索复杂度的新技术。未来工作将把基于 CPU 的 CBS 优化与 GPU 并行化相结合，以降低搜索复杂度并解决内存限制问题。",
     "body"),
    ("In addition, GACBS employs fixed-size arrays instead of dynamic arrays to prioritize computational efficiency. However, GACBS requires adjustment of array sizes to accommodate real-world applications. Future efforts will implement dynamic memory allocation to enhance the adaptability of GACBS.",
     "此外，为优先保证计算效率，GACBS 使用固定大小数组而非动态数组。然而，GACBS 需要调整数组大小以适应真实应用的具体需求。未来工作将实现动态内存分配机制，以增强 GACBS 的适应性。",
     "body"),
    ("Declarations of conflict of interest: The authors declared that they have no conflicts of interest to this work.",
     "利益冲突声明：作者声明其与本文工作不存在利益冲突。",
     "body"),
    ("Open Access: This article is licensed under a Creative Commons Attribution 4.0 International License, which permits use, sharing, adaptation, distribution, and reproduction in any medium or format, as long as appropriate credit is given to the original author(s) and the source, a link to the Creative Commons licence is provided, and changes are indicated if made.",
     "开放获取：本文采用 Creative Commons Attribution 4.0 International License 授权。只要适当注明原作者和来源，提供 Creative Commons 许可协议链接，并在作出修改时予以说明，即允许以任何媒介或格式使用、共享、改编、分发和复制本文。",
     "body"),
    ("The images or other third-party material in this article are included in the article's Creative Commons licence unless indicated otherwise in a credit line. If material is not included in the licence and the intended use is not permitted by law or exceeds permitted use, permission must be obtained directly from the copyright holder. The licence is available at http://creativecommons.org/licenses/by/4.0/.",
     "除非图注或版权说明另有注明，本文中的图片或其他第三方材料均包含在本文的 Creative Commons 许可中。如果某材料未包含在该许可中，且预期使用不受法律允许或超出许可范围，则需要直接向版权持有人取得许可。许可协议见 http://creativecommons.org/licenses/by/4.0/。",
     "body"),
    ("References", "参考文献", "heading"),
    ("[1] J. Duan, S. Yu, H. L. Tan, H. Zhu, C. Tan. A survey of embodied AI: From simulators to research tasks. IEEE Transactions on Emerging Topics in Computational Intelligence, vol. 6, no. 2, pp. 230-244, 2022. DOI: 10.1109/TETCI.2022.3141105.",
     "[1] J. Duan 等。embodied AI 综述：从仿真器到研究任务。发表于 IEEE Transactions on Emerging Topics in Computational Intelligence，2022 年，第 6 卷第 2 期，第 230-244 页，DOI: 10.1109/TETCI.2022.3141105。",
     "body"),
    ("[2] Y. Liu, W. Chen, Y. Bai, X. Liang, G. Li, W. Gao, L. Lin. Aligning cyber space with physical world: A comprehensive survey on embodied AI, [Online], Available: https://arxiv.org/abs/2407.06886, 2024.",
     "[2] Y. Liu 等。将网络空间与物理世界对齐：关于 embodied AI 的综合综述。在线可得：https://arxiv.org/abs/2407.06886，2024 年。",
     "body"),
    ("[3] N. Roy, I. Posner, T. Barfoot, P. Beaudoin, Y. Bengio, J. Bohg, O. Brock, I. Depatie, D. Fox, D. Koditschek, T. Lozano-Perez, V. Mansinghka, C. Pal, B. Richards, D. Sadigh, S. Schaal, G. Sukhatme, D. Therien, M. Toussaint, M. Van de Panne. From machine learning to robotics: Challenges and opportunities for embodied intelligence, [Online], Available: https://arxiv.org/abs/2110.15245, 2021.",
     "[3] N. Roy 等。从机器学习到机器人学：embodied intelligence 的挑战与机遇。在线可得：https://arxiv.org/abs/2110.15245，2021 年。",
     "body"),
    ("[4] R. Gong. Advancing the Cognitive Abilities of Embodied Agents: Large-scale Simulations and Multi-agent Collaborations, Ph.D. dissertation, University of California, USA, 2024.",
     "[4] R. Gong。提升 embodied agents 的认知能力：大规模仿真与多智能体协作。博士学位论文，美国加利福尼亚大学，2024 年。",
     "body"),
    ("[5] E. Seraj. Embodied, intelligent communication for multi-agent cooperation. In Proceedings of the 37th AAAI Conference on Artificial Intelligence, Washington DC, USA, pp. 16135-16136, 2023. DOI: 10.1609/aaai.v37i13.26928.",
     "[5] E. Seraj。面向多智能体协作的具身智能通信。发表于第 37 届 AAAI Conference on Artificial Intelligence，美国华盛顿特区，第 16135-16136 页，2023 年，DOI: 10.1609/aaai.v37i13.26928。",
     "body"),
    ("[6] H. Zhang, Z. Wang, Q. Lyu, Z. Zhang, S. Chen, T. Shu, B. Dariush, K. Lee, Y. Du, C. Gan. COMBO: Compositional world models for embodied multi-agent cooperation, [Online], Available: https://arxiv.org/abs/2404.10775, 2024.",
     "[6] H. Zhang 等。COMBO：用于 embodied multi-agent cooperation 的组合式世界模型。在线可得：https://arxiv.org/abs/2404.10775，2024 年。",
     "body"),
    ("[7] R. Morris, C. S. Pasareanu, K. S. Luckow, W. Malik, H. Ma, T. K. S. Kumar, S. Koenig. Planning, scheduling and monitoring for airport surface operations. In Proceedings of the 30th AAAI Conference on Artificial Intelligence, Phoenix, USA, 2016.",
     "[7] R. Morris 等。机场场面运行的规划、调度与监控。发表于第 30 届 AAAI Conference on Artificial Intelligence，美国凤凰城，2016 年。",
     "body"),
    ("[8] S. Choudhury, K. Solovey, M. Kochenderfer, M. Pavone. Coordinated multi-agent pathfinding for drones and trucks over road networks. In Proceedings of the 21st International Conference on Autonomous Agents and Multiagent Systems, pp. 272-280, 2022.",
     "[8] S. Choudhury 等。面向道路网络上无人机与卡车的协调 multi-agent pathfinding。发表于第 21 届 International Conference on Autonomous Agents and Multiagent Systems，第 272-280 页，2022 年。",
     "body"),
    ("[9] N. M. Kou, C. Peng, H. Ma, T. K. S. Kumar, S. Koenig. Idle time optimization for target assignment and path finding in sortation centers. In Proceedings of the 34th AAAI Conference on Artificial Intelligence, New York, USA, pp. 9925-9932, 2020. DOI: 10.1609/aaai.v34i06.6547.",
     "[9] N. M. Kou 等。分拣中心中目标分配与路径查找的空闲时间优化。发表于第 34 届 AAAI Conference on Artificial Intelligence，美国纽约，第 9925-9932 页，2020 年，DOI: 10.1609/aaai.v34i06.6547。",
     "body"),
    ("[10] H. Ma, J. Yang, L. Cohen, T. K. Kumar, S. Koenig. Feasibility study: Moving non-homogeneous teams in congested video game environments. In Proceedings of the 13th AAAI Conference on Artificial Intelligence and Interactive Digital Entertainment, Snowbird, USA, pp. 270-272, 2017. DOI: 10.1609/aiide.v13i1.12919.",
     "[10] H. Ma 等。可行性研究：在拥挤电子游戏环境中移动异构团队。发表于第 13 届 AAAI Conference on Artificial Intelligence and Interactive Digital Entertainment，美国 Snowbird，第 270-272 页，2017 年，DOI: 10.1609/aiide.v13i1.12919。",
     "body"),
    ("[11] J. Yu, S. LaValle. Structure and intractability of optimal multi-robot path planning on graphs. In Proceedings of the 27th AAAI Conference on Artificial Intelligence, Bellevue, USA, pp. 1443-1449, 2013. DOI: 10.1609/aaai.v27i1.8541.",
     "[11] J. Yu、S. LaValle。图上最优多机器人路径规划的结构与难解性。发表于第 27 届 AAAI Conference on Artificial Intelligence，美国 Bellevue，第 1443-1449 页，2013 年，DOI: 10.1609/aaai.v27i1.8541。",
     "body"),
    ("[12] H. Ma, C. Tovey, G. Sharon, T. K. S. Kumar, S. Koenig. Multi-agent path finding with payload transfers and the package-exchange robot-routing problem. In Proceedings of the 30th AAAI Conference on Artificial Intelligence, Phoenix, USA, pp. 3166-3173, 2016. DOI: 10.1609/aaai.v30i1.10409.",
     "[12] H. Ma 等。带载荷转移的 multi-agent path finding 与包裹交换机器人路径问题。发表于第 30 届 AAAI Conference on Artificial Intelligence，美国凤凰城，第 3166-3173 页，2016 年，DOI: 10.1609/aaai.v30i1.10409。",
     "body"),
    ("[13] J. Yu. Intractability of optimal multirobot path planning on planar graphs. IEEE Robotics and Automation Letters, vol. 1, no. 1, pp. 33-40, 2016. DOI: 10.1109/LRA.2015.2503143.",
     "[13] J. Yu。平面图上最优多机器人路径规划的难解性。发表于 IEEE Robotics and Automation Letters，2016 年，第 1 卷第 1 期，第 33-40 页，DOI: 10.1109/LRA.2015.2503143。",
     "body"),
    ("[14] J. Banff, N. Basilico, F. Amigoni. Intractability of time-optimal multirobot path planning on 2D grid graphs with holes. IEEE Robotics and Automation Letters, vol. 2, no. 4, pp. 1941-1947, 2017. DOI: 10.1109/LRA.2017.2715406.",
     "[14] J. Banff 等。带孔二维网格图上时间最优多机器人路径规划的难解性。发表于 IEEE Robotics and Automation Letters，2017 年，第 2 卷第 4 期，第 1941-1947 页，DOI: 10.1109/LRA.2017.2715406。",
     "body"),
    ("[15] J. Li, D. Harabor, P. J. Stuckey, H. Ma, G. Gange, S. Koenig. Pairwise symmetry reasoning for multi-agent path finding search. Artificial Intelligence, vol. 301, Article number 103574, 2021. DOI: 10.1016/j.artint.2021.103574.",
     "[15] J. Li 等。multi-agent path finding search 中的成对对称性推理。发表于 Artificial Intelligence，2021 年，第 301 卷，文章号 103574，DOI: 10.1016/j.artint.2021.103574。",
     "body"),
    ("[16] H. Zhang, J. Li, P. Surynek, T. K. S. Kumar, S. Koenig. Multi-agent path finding with mutex propagation. Artificial Intelligence, vol. 311, Article number 103766, 2022. DOI: 10.1016/j.artint.2022.103766.",
     "[16] H. Zhang 等。带 mutex propagation 的 multi-agent path finding。发表于 Artificial Intelligence，2022 年，第 311 卷，文章号 103766，DOI: 10.1016/j.artint.2022.103766。",
     "body"),
    ("[17] S. Hu, D. D. Harabor, G. Gange, P. J. Stuckey, N. R. Sturtevant. Multi-agent path finding with temporal jump point search. In Proceedings of the 32nd International Conference on Automated Planning and Scheduling, Singapore, pp. 169-173, 2022. DOI: 10.1609/icaps.v32i1.19798.",
     "[17] S. Hu 等。带 temporal jump point search 的 multi-agent path finding。发表于第 32 届 International Conference on Automated Planning and Scheduling，新加坡，第 169-173 页，2022 年，DOI: 10.1609/icaps.v32i1.19798。",
     "body"),
    ("[18] Z. Yang, M. Tang, Z. Li, Z. Ren, Q. Zhang. GPU accelerated polar harmonic transforms for feature extraction in ITS applications. IEEE Access, vol. 8, pp. 95099-95108, 2020. DOI: 10.1109/ACCESS.2020.2995392.",
     "[18] Z. Yang 等。用于 ITS 应用中特征提取的 GPU 加速 polar harmonic transforms。发表于 IEEE Access，2020 年，第 8 卷，第 95099-95108 页，DOI: 10.1109/ACCESS.2020.2995392。",
     "body"),
    ("[19] M. Tang, Z. Li, Z. Yang, Y. Zhan, J. Su, W. Yu. GPU accelerated polar Fourier analysis for feature extraction. In Proceedings of IEEE International Conference on Image Processing, IEEE, Abu Dhabi, UAE, pp. 1406-1410, 2020. DOI: 10.1109/ICIP40778.2020.9191179.",
     "[19] M. Tang 等。用于特征提取的 GPU 加速 polar Fourier analysis。发表于 IEEE International Conference on Image Processing，阿联酋阿布扎比，第 1406-1410 页，2020 年，DOI: 10.1109/ICIP40778.2020.9191179。",
     "body"),
    ("[20] J. Gmys. Exactly solving hard permutation flowshop scheduling problems on Peta-scale GPU-accelerated supercomputers. INFORMS Journal on Computing, vol. 34, no. 5, pp. 2502-2522, 2022. DOI: 10.1287/ijoc.2022.1193.",
     "[20] J. Gmys。在 Peta 级 GPU 加速超级计算机上精确求解困难 permutation flowshop scheduling 问题。发表于 INFORMS Journal on Computing，2022 年，第 34 卷第 5 期，第 2502-2522 页，DOI: 10.1287/ijoc.2022.1193。",
     "body"),
    ("[21] G. Sharon, R. Stern, A. Felner, N. R. Sturtevant. Conflict-based search for optimal multi-agent pathfinding. Artificial Intelligence, vol. 219, pp. 40-66, 2015. DOI: 10.1016/j.artint.2014.11.006.",
     "[21] G. Sharon 等。用于最优 multi-agent pathfinding 的 Conflict-based search。发表于 Artificial Intelligence，2015 年，第 219 卷，第 40-66 页，DOI: 10.1016/j.artint.2014.11.006。",
     "body"),
    ("[22] L. Luo, M. Wong, W. M. Hwu. An effective GPU implementation of breadth-first search. In Proceedings of the 47th Design Automation Conference, IEEE, Anaheim, USA, pp. 52-55, 2010.",
     "[22] L. Luo、M. Wong、W. M. Hwu。breadth-first search 的一种有效 GPU 实现。发表于第 47 届 Design Automation Conference，美国 Anaheim，第 52-55 页，2010 年。",
     "body"),
    ("[23] Y. Zhou, J. Zeng. Massively parallel A* search on a GPU. In Proceedings of the 29th AAAI Conference on Artificial Intelligence, Austin, USA, pp. 1248-1254, 2015. DOI: 10.1609/aaai.v29i1.9367.",
     "[23] Y. Zhou、J. Zeng。GPU 上的大规模并行 A* search。发表于第 29 届 AAAI Conference on Artificial Intelligence，美国 Austin，第 1248-1254 页，2015 年，DOI: 10.1609/aaai.v29i1.9367。",
     "body"),
    ("[24] V. Rahmani, N. Pelechano. Multi-agent parallel hierarchical path finding in navigation meshes (MA-HNA*). Computers & Graphics, vol. 86, pp. 1-14, 2020. DOI: 10.1016/j.cag.2019.10.006.",
     "[24] V. Rahmani、N. Pelechano。导航网格中的 multi-agent parallel hierarchical path finding (MA-HNA*)。发表于 Computers & Graphics，2020 年，第 86 卷，第 1-14 页，DOI: 10.1016/j.cag.2019.10.006。",
     "body"),
    ("[25] A. Bleiweiss. GPU accelerated pathfinding. In Proceedings of the 23rd ACM SIGGRAPH/EUROGRAPHICS Symposium on Graphics Hardware, Sarajevo, Bosnia and Herzegovina, pp. 65-74, 2008.",
     "[25] A. Bleiweiss。GPU accelerated pathfinding。发表于第 23 届 ACM SIGGRAPH/EUROGRAPHICS Symposium on Graphics Hardware，波黑萨拉热窝，第 65-74 页，2008 年。",
     "body"),
    ("[26] P. E. Hart, N. J. Nilsson, B. Raphael. A formal basis for the heuristic determination of minimum cost paths. IEEE Transactions on Systems Science and Cybernetics, vol. 4, no. 2, pp. 100-107, 1968. DOI: 10.1109/TSSC.1968.300136.",
     "[26] P. E. Hart、N. J. Nilsson、B. Raphael。启发式确定最小成本路径的形式基础。发表于 IEEE Transactions on Systems Science and Cybernetics，1968 年，第 4 卷第 2 期，第 100-107 页，DOI: 10.1109/TSSC.1968.300136。",
     "body"),
    ("[27] T. Standley. Finding optimal solutions to cooperative pathfinding problems. In Proceedings of the 24th AAAI Conference on Artificial Intelligence, Atlanta, USA, pp. 173-178, 2010. DOI: 10.1609/aaai.v24i1.7564.",
     "[27] T. Standley。寻找 cooperative pathfinding 问题的最优解。发表于第 24 届 AAAI Conference on Artificial Intelligence，美国 Atlanta，第 173-178 页，2010 年，DOI: 10.1609/aaai.v24i1.7564。",
     "body"),
    ("[28] P. Surynek. Non-refined abstractions in counterexample guided abstraction refinement for multi-agent path finding. In Proceedings of the 35th International Conference on Tools with Artificial Intelligence, IEEE, Atlanta, USA, pp. 333-340, 2023. DOI: 10.1109/ICTAI59109.2023.00055.",
     "[28] P. Surynek。multi-agent path finding 的反例引导抽象精化中的非精化抽象。发表于第 35 届 International Conference on Tools with Artificial Intelligence，IEEE，美国 Atlanta，第 333-340 页，2023 年，DOI: 10.1109/ICTAI59109.2023.00055。",
     "body"),
    ("Author biographies", "作者简介", "heading"),
    ("Mingkai Tang received the B.Eng. degree in computer science and technology engineering from Guangdong University of Technology, China in 2019. He is currently a Ph.D. candidate in Computer Science and Engineering at the Hong Kong University of Science and Technology. His research interests include multi-agent pathfinding, GPU acceleration, and planning.",
     "Mingkai Tang 于 2019 年获得中国广东工业大学计算机科学与技术工程专业工学学士学位。目前，他是香港科技大学计算机科学与工程专业博士研究生。其研究兴趣包括 multi-agent pathfinding、GPU acceleration 和 planning。",
     "body"),
    ("Ren Xin received the B.Eng. degree from Ocean University of China in 2018 and the M.Sc. degree in mechanical engineering from the Hong Kong University of Science and Technology in 2019. He is currently a Ph.D. candidate in robotics and autonomous systems at HKUST. His research interests include learning-based and traditional planning and control for robots.",
     "Ren Xin 于 2018 年获得中国海洋大学工学学士学位，并于 2019 年获得香港科技大学机械工程硕士学位。目前，他是香港科技大学机器人与自主系统方向博士研究生。其研究兴趣包括面向机器人的 learning-based 与 traditional planning and control。",
     "body"),
    ("Chao Fang received the B.Eng. degree from Tianjin University in 2019. He is currently a Ph.D. candidate in information and communication engineering at Nanjing University. His research interest is algorithm-hardware co-optimization for deep neural networks, especially efficient algorithms and architectures for DNNs and integration of DNN accelerators with RISC-V processors.",
     "Chao Fang 于 2019 年获得天津大学工学学士学位。目前，他是南京大学信息与通信工程专业博士研究生。其研究兴趣是深度神经网络的算法-硬件协同优化，尤其包括 DNN 高效算法与架构，以及 DNN 加速器与 RISC-V 处理器的集成。",
     "body"),
    ("Yuanhang Li received the B.Sc. degree from Xiamen University, China in 2021. Since 2022, he has been a Ph.D. candidate in Electronic and Computer Engineering at HKUST. His research interests include multi-object tracking, trajectory planning algorithms, and reinforcement learning.",
     "Yuanhang Li 于 2021 年获得中国厦门大学理学学士学位。自 2022 年起，他在香港科技大学电子与计算机工程系攻读博士学位。其研究兴趣包括 multi-object tracking、trajectory planning algorithms 和 reinforcement learning。",
     "body"),
    ("Hongji Liu received the B.Eng. degree in software engineering from Sun Yat-sen University, China in 2019. He is a Ph.D. candidate in robotics and autonomous systems at the Intelligent Autonomous Driving Center, HKUST. His research interests include high-definition map generation, state estimation, and simultaneous localization and mapping (SLAM).",
     "Hongji Liu 于 2019 年获得中国中山大学软件工程专业工学学士学位。他是香港科技大学智能自动驾驶中心机器人与自主系统方向博士研究生。其研究兴趣包括高精地图生成、状态估计和 simultaneous localization and mapping (SLAM)。",
     "body"),
    ("Jin Wu received the B.Sc. degree from the University of Electronic Science and Technology of China and the Ph.D. degree from the Department of Electronic and Computer Engineering at HKUST. He is currently a full professor at the School of Intelligent Science and Technology, University of Science and Technology Beijing. His research interests include attitude/pose estimation in robotics and related work in prototyping, circuit/systems, and mechatronics design.",
     "Jin Wu 获得中国电子科技大学理学学士学位，并获得香港科技大学电子与计算机工程系博士学位。目前，他是北京科技大学智能科学与技术学院教授。其研究兴趣包括机器人中的姿态/位姿估计，以及原型设计、电路/系统和机电一体化设计等相关研究。",
     "body"),
]


def build_doc():
    doc = Document()
    section = doc.sections[0]
    section.page_width = Cm(21)
    section.page_height = Cm(29.7)
    section.top_margin = Cm(2.2)
    section.bottom_margin = Cm(2.2)
    section.left_margin = Cm(2.4)
    section.right_margin = Cm(2.4)
    add_page_number_footer(section)

    styles = doc.styles
    normal = styles["Normal"]
    normal.font.name = "Times New Roman"
    normal._element.rPr.rFonts.set(qn("w:eastAsia"), "SimSun")
    normal.font.size = Pt(10.5)

    meta = doc.add_paragraph()
    meta.alignment = WD_ALIGN_PARAGRAPH.CENTER
    set_para(meta, space_after=12)
    add_text(meta, "Chinese-English paragraph-aligned translation. Keywords are retained in English as requested.", size=9, color=(90, 90, 90))

    for en, zh, kind in PAIRS:
        add_pair(doc, en, zh, kind)

    doc.save(OUT)
    print(OUT.resolve())


if __name__ == "__main__":
    build_doc()
