import fs from "node:fs/promises";
import path from "node:path";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

const baseDir = process.argv[2];
if (!baseDir) throw new Error("usage: node build_cloud_local_corridor500_workbook.mjs <comparison-dir>");

const wb = Workbook.create();
const summary = wb.worksheets.add("结论摘要");

async function importCsv(fileName, sheetName) {
  const text = await fs.readFile(path.join(baseDir, fileName), "utf8");
  const rows = [];
  let row = [];
  let field = "";
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') {
        field += '"';
        i++;
      } else if (ch === '"') {
        quoted = false;
      } else {
        field += ch;
      }
    } else if (ch === '"') {
      quoted = true;
    } else if (ch === ",") {
      row.push(field);
      field = "";
    } else if (ch === "\n") {
      row.push(field.replace(/\r$/, ""));
      rows.push(row);
      row = [];
      field = "";
    } else {
      field += ch;
    }
  }
  if (field.length || row.length) {
    row.push(field.replace(/\r$/, ""));
    rows.push(row);
  }
  const width = Math.max(...rows.map((r) => r.length));
  const normalized = rows.map((r, rowIndex) => {
    const out = [...r];
    while (out.length < width) out.push("");
    if (rowIndex > 0) {
      for (let c = 0; c < out.length; c++) {
        const v = out[c];
        if (/^-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(v)) out[c] = Number(v);
        else if (v === "true") out[c] = true;
        else if (v === "false") out[c] = false;
      }
    }
    return out;
  });
  const sheet = wb.worksheets.add(sheetName);
  if (normalized.length && width) {
    sheet.getRangeByIndexes(0, 0, normalized.length, width).values = normalized;
  }
  return sheet;
}

const modeSheet = await importCsv("platform_mode_summary_balanced.csv", "平台汇总");
const pairSheet = await importCsv("within_platform_pairwise_strict_common.csv", "严格配对");
const crossSheet = await importCsv("cross_platform_mode_summary_balanced.csv", "跨平台同例");
const mapSheet = await importCsv("map_agent_mode_summary_balanced.csv", "地图智能体");
const mismatchSheet = await importCsv("cross_platform_cost_mismatches.csv", "代价不一致");
const detailSheet = await importCsv("strict_common_runs_balanced.csv", "共同运行明细");
const notes = wb.worksheets.add("数据说明");

summary.showGridLines = false;
summary.mergeCells("A1:H1");
summary.getRange("A1").values = [["GACBS 走廊500：本地与云端同案例对比"]];
summary.getRange("A1:H1").format = {
  fill: "#17365D",
  font: { bold: true, color: "#FFFFFF", size: 18 },
  horizontalAlignment: "center",
  verticalAlignment: "center",
};
summary.getRange("A1:H1").format.rowHeight = 34;

summary.mergeCells("A3:H4");
summary.getRange("A3").values = [[
  "结论：在336个两端均已完成且五策略齐全的相同案例上，PC与PC+走廊策略在成功数和PAR-2上均一致优于基础GACBS，趋势对策略性结论提供强支持；但本批次不含CPUCBS/MixCBS，也没有单独的走廊-only模式，因此不能视为对原GACBS论文全部基线结论或走廊独立贡献的完整复现。",
]];
summary.getRange("A3:H4").format = {
  fill: "#E2F0D9",
  font: { bold: true, color: "#1F4E2C", size: 11 },
  wrapText: true,
  verticalAlignment: "center",
  borders: { preset: "outside", style: "medium", color: "#70AD47" },
};

summary.getRange("A6:B12").values = [
  ["快照指标", "数值"],
  ["本地快照记录", 2120],
  ["云端原批次记录", 2000],
  ["云端补充快照记录", 11],
  ["本地五策略完整案例", 420],
  ["云端五策略完整案例", 400],
  ["两端严格共同完整案例", 336],
];
summary.getRange("A6:B6").format = { fill: "#4472C4", font: { bold: true, color: "#FFFFFF" } };
summary.getRange("A7:B12").format.borders = { preset: "inside", style: "thin", color: "#D9E2F3" };
summary.getRange("B7:B12").format.numberFormat = "#,##0";

summary.getRange("D6:H6").values = [["严格同案例比较", "本地：测试/基线成功", "本地PAR-2变化", "云端：测试/基线成功", "云端PAR-2变化"]];
summary.getRange("D7:D11").values = [
  ["PC vs GACBS"],
  ["fixed-k1 vs PC"],
  ["fixed-k8 vs PC"],
  ["adaptive-k8 vs PC"],
  ["PC+adaptive vs GACBS"],
];
// 严格配对表中：云端位于2-6行，本地位于7-11行。
for (let i = 0; i < 5; i++) {
  const outRow = 7 + i;
  const cloudRow = 2 + i;
  const localRow = 7 + i;
  summary.getRange(`E${outRow}`).formulas = [[`='严格配对'!F${localRow}&"/"&'严格配对'!G${localRow}`]];
  summary.getRange(`F${outRow}`).formulas = [[`='严格配对'!P${localRow}/100`]];
  summary.getRange(`G${outRow}`).formulas = [[`='严格配对'!F${cloudRow}&"/"&'严格配对'!G${cloudRow}`]];
  summary.getRange(`H${outRow}`).formulas = [[`='严格配对'!P${cloudRow}/100`]];
}
summary.getRange("D6:H6").format = { fill: "#4472C4", font: { bold: true, color: "#FFFFFF" }, wrapText: true };
summary.getRange("D7:H11").format.borders = { preset: "inside", style: "thin", color: "#D9E2F3" };
summary.getRange("F7:F11").format.numberFormat = "0.0%";
summary.getRange("H7:H11").format.numberFormat = "0.0%";

summary.getRange("J2:L7").values = [
  ["模式", "本地成功率", "云端成功率"],
  ["GACBS", null, null],
  ["GACBS+PC", null, null],
  ["fixed-k1", null, null],
  ["fixed-k8", null, null],
  ["adaptive-k8", null, null],
];
for (let i = 0; i < 5; i++) {
  const r = 3 + i;
  summary.getRange(`K${r}`).formulas = [[`='平台汇总'!G${7 + i}`]];
  summary.getRange(`L${r}`).formulas = [[`='平台汇总'!G${2 + i}`]];
}
summary.getRange("K3:L7").format.numberFormat = "0.0%";

summary.getRange("J10:L15").values = [
  ["模式", "本地PAR-2(s)", "云端PAR-2(s)"],
  ["GACBS", null, null],
  ["GACBS+PC", null, null],
  ["fixed-k1", null, null],
  ["fixed-k8", null, null],
  ["adaptive-k8", null, null],
];
for (let i = 0; i < 5; i++) {
  const r = 11 + i;
  summary.getRange(`K${r}`).formulas = [[`='平台汇总'!J${7 + i}`]];
  summary.getRange(`L${r}`).formulas = [[`='平台汇总'!J${2 + i}`]];
}
summary.getRange("K11:L15").format.numberFormat = "0.0";

const successChart = summary.charts.add("bar", summary.getRange("J2:L7"));
successChart.title = "五策略成功率（各平台完整案例）";
successChart.hasLegend = true;
successChart.yAxis = { numberFormatCode: "0%", min: 0, max: 0.4 };
successChart.setPosition("A15", "H31");

const par2Chart = summary.charts.add("bar", summary.getRange("J10:L15"));
par2Chart.title = "五策略PAR-2（越低越好）";
par2Chart.hasLegend = true;
par2Chart.yAxis = { numberFormatCode: "0", min: 0, max: 120 };
par2Chart.setPosition("I18", "P31");

summary.mergeCells("A33:P35");
summary.getRange("A33").values = [[
  "解释边界：跨平台速度比仅作描述，云端与本地的操作系统、GPU及编译产物不同。策略结论主要来自各平台内部的严格成对比较。云端基础GACBS存在较多非超时失败，可能压低其表现；另有5条两端都成功但final_cost不一致的记录，需在最终论文统计前复核。",
]];
summary.getRange("A33:P35").format = { fill: "#FFF2CC", font: { color: "#7F6000" }, wrapText: true, verticalAlignment: "center" };
summary.freezePanes.freezeRows(1);

const dataSheets = [modeSheet, pairSheet, crossSheet, mapSheet, mismatchSheet, detailSheet];
for (const sheet of dataSheets) {
  sheet.showGridLines = false;
  sheet.freezePanes.freezeRows(1);
  const used = sheet.getUsedRange(true);
  const rowCount = used.rowCount;
  const colCount = used.columnCount;
  if (rowCount > 0 && colCount > 0) {
    sheet.getRangeByIndexes(0, 0, 1, colCount).format = {
      fill: "#4472C4",
      font: { bold: true, color: "#FFFFFF" },
      wrapText: true,
    };
    if (rowCount > 1) {
      sheet.getRangeByIndexes(1, 0, rowCount - 1, colCount).format.borders = {
        preset: "inside",
        style: "thin",
        color: "#E7E6E6",
      };
    }
    used.format.autofitColumns();
    used.format.autofitRows();
  }
}

modeSheet.getRange("G2:G100").format.numberFormat = "0.0%";
modeSheet.getRange("H2:J100").format.numberFormat = "0.000";
pairSheet.getRange("J2:J100").format.numberFormat = "0.00E+00";
pairSheet.getRange("L2:M100").format.numberFormat = "0.000";
pairSheet.getRange("N2:P100").format.numberFormat = "0.0";
crossSheet.getRange("L2:M100").format.numberFormat = "0.000";
mapSheet.getRange("I2:I500").format.numberFormat = "0.0%";
mapSheet.getRange("J2:K500").format.numberFormat = "0.000";

// Keep wide analytical tables usable without letting path/text columns dominate.
for (const s of [modeSheet, pairSheet, crossSheet, mapSheet, mismatchSheet]) {
  const used = s.getUsedRange(true);
  used.format.columnWidth = 15;
  s.getRange("A:A").format.columnWidth = 12;
  s.getRange("B:B").format.columnWidth = 28;
}
modeSheet.getRange("A1:J1").format.rowHeight = 34;
modeSheet.getRange("H:J").format.columnWidth = 24;
pairSheet.getRange("A1:R1").format.rowHeight = 42;
pairSheet.getRange("B:B").format.columnWidth = 34;
pairSheet.getRange("C:D").format.columnWidth = 20;
pairSheet.getRange("E:K").format.columnWidth = 17;
pairSheet.getRange("L:M").format.columnWidth = 24;
pairSheet.getRange("N:P").format.columnWidth = 20;
pairSheet.getRange("Q:R").format.columnWidth = 22;
crossSheet.getRange("A1:O1").format.rowHeight = 42;
crossSheet.getRange("B:B").format.columnWidth = 24;
crossSheet.getRange("C:K").format.columnWidth = 17;
crossSheet.getRange("L:M").format.columnWidth = 22;
crossSheet.getRange("N:O").format.columnWidth = 18;
mapSheet.getRange("A1:K1").format.rowHeight = 36;
mismatchSheet.getRange("A1:V1").format.rowHeight = 42;
detailSheet.getUsedRange(true).format.columnWidth = 14;
detailSheet.getRange("A:G").format.columnWidth = 18;
detailSheet.getRange("A1:V1").format.rowHeight = 42;

notes.showGridLines = false;
notes.getRange("A1:B1").values = [["项目", "说明"]];
notes.getRange("A2:B12").values = [
  ["快照时间", "2026-08-11 06:52（补充批次下载时为11条；本地快照为2120条）"],
  ["严格匹配键", "map + agents + instance + scenario_block + mode + repetition + seed"],
  ["平衡样本规则", "仅保留同一平台内五种模式均恰有一条记录的案例；跨平台主比较再取两端完整案例交集"],
  ["共同样本", "336个完整案例 × 5种模式 = 1680条严格同案例记录"],
  ["时间上限", "60秒；PAR-2将所有非成功记录计为120秒"],
  ["本地原始表", "../local-snapshot/summary.csv"],
  ["云端原2000条", "../original2000/summary.csv"],
  ["云端补充快照", "../supplement-current/summary.csv"],
  ["云端原批次状态", "最终校验失败源于旧Linux续跑键未包含map，原有2000条数据本身已保存且未覆盖"],
  ["不可直接回答", "本批次不含CPUCBS/MixCBS，不能直接验证GACBS相对论文全部基线；也无corridor-only模式，不能隔离走廊单独贡献"],
  ["需复核", "云端非超时失败以及5条跨平台成功但final_cost不一致记录"],
];
notes.getRange("A1:B1").format = { fill: "#4472C4", font: { bold: true, color: "#FFFFFF" } };
notes.getRange("A2:B12").format = { wrapText: true, verticalAlignment: "top" };
notes.getRange("A:A").format.columnWidth = 22;
notes.getRange("B:B").format.columnWidth = 90;
notes.freezePanes.freezeRows(1);

summary.getRange("A:P").format.columnWidth = 13;
summary.getRange("A:A").format.columnWidth = 24;
summary.getRange("D:D").format.columnWidth = 28;
summary.getRange("E:H").format.columnWidth = 18;
summary.getRange("J:J").format.columnWidth = 18;

const inspect = await wb.inspect({
  kind: "table",
  sheetId: "结论摘要",
  range: "A1:P35",
  include: "values,formulas",
  tableMaxRows: 35,
  tableMaxCols: 16,
  maxChars: 9000,
});
console.log(inspect.ndjson);
const errors = await wb.inspect({
  kind: "match",
  searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A",
  options: { useRegex: true, maxResults: 100 },
  summary: "final formula error scan",
});
console.log(errors.ndjson);

const qaDir = path.join(baseDir, "qa");
await fs.mkdir(qaDir, { recursive: true });
for (const [sheetName, range] of [
  ["结论摘要", "A1:P35"],
  ["平台汇总", "A1:J12"],
  ["严格配对", "A1:R12"],
  ["跨平台同例", "A1:O8"],
  ["地图智能体", "A1:K25"],
  ["代价不一致", "A1:V10"],
  ["共同运行明细", "A1:V20"],
  ["数据说明", "A1:B12"],
]) {
  const preview = await wb.render({ sheetName, range, scale: 1, format: "png" });
  await fs.writeFile(path.join(qaDir, `${sheetName}.png`), new Uint8Array(await preview.arrayBuffer()));
}

const output = await SpreadsheetFile.exportXlsx(wb);
await output.save(path.join(baseDir, "GACBS云端与本地同案例对比.xlsx"));
