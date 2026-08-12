import fs from "node:fs/promises";
import path from "node:path";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

const statsDir = process.argv[2];
const outputPath = process.argv[3];
if (!statsDir || !outputPath) throw new Error("usage: node build_corridor500_map_agent_workbook.mjs <stats-dir> <output.xlsx>");

function parseCsv(text) {
  const rows = [];
  let row = [], field = "", quoted = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ",") { row.push(field); field = ""; }
    else if (ch === "\n") { row.push(field.replace(/\r$/, "")); rows.push(row); row = []; field = ""; }
    else field += ch;
  }
  if (field.length || row.length) { row.push(field.replace(/\r$/, "")); rows.push(row); }
  return rows;
}

function typed(v) {
  if (v === "") return null;
  if (/^-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(v)) return Number(v);
  if (v === "true") return true;
  if (v === "false") return false;
  return v;
}

async function readCsv(name) {
  const rows = parseCsv(await fs.readFile(path.join(statsDir, name), "utf8"));
  return rows.map((r, i) => i === 0 ? r : r.map(typed));
}

const full = await readCsv("map_agent_mode_statistics.csv");
const completed = await readCsv("completed_pivot.csv");
const success = await readCsv("success_count_pivot.csv");
const rates = await readCsv("success_rate_pivot.csv");
const par2 = await readCsv("par2_pivot.csv");
const ctSuccess = await readCsv("ct_nodes_success_mean_pivot.csv");
const ctAll = await readCsv("ct_nodes_all_mean_pivot.csv");
const completeness = await readCsv("cell_completeness.csv");
const meta = JSON.parse(await fs.readFile(path.join(statsDir, "snapshot_metadata.json"), "utf8"));

const wb = Workbook.create();
const overview = wb.worksheets.add("总览与口径");

function addMatrixSheet(name, rows, percent = false) {
  const s = wb.worksheets.add(name);
  s.getRangeByIndexes(0, 0, rows.length, rows[0].length).values = rows;
  styleDataSheet(s, rows.length, rows[0].length);
  if (percent && rows.length > 1 && rows[0].length > 3) {
    s.getRangeByIndexes(1, 3, rows.length - 1, rows[0].length - 3).format.numberFormat = "0.0%";
    s.getRangeByIndexes(1, 3, rows.length - 1, rows[0].length - 3).conditionalFormats.add("colorScale", {
      colors: ["#F8696B", "#FFEB84", "#63BE7B"], thresholds: ["min", "50%", "max"],
    });
  }
  return s;
}

function styleDataSheet(s, rows, cols) {
  s.showGridLines = false;
  s.freezePanes.freezeRows(1);
  s.freezePanes.freezeColumns(3);
  s.getRangeByIndexes(0, 0, 1, cols).format = {
    fill: "#4472C4", font: { bold: true, color: "#FFFFFF" }, wrapText: true,
  };
  s.getRangeByIndexes(0, 0, 1, cols).format.rowHeight = 40;
  if (rows > 1) s.getRangeByIndexes(1, 0, rows - 1, cols).format.borders = { preset: "inside", style: "thin", color: "#E7E6E6" };
  s.getUsedRange(true).format.columnWidth = 15;
  s.getRange("A:C").format.columnWidth = 22;
}

overview.showGridLines = false;
overview.mergeCells("A1:H1");
overview.getRange("A1").values = [["GACBS走廊500：每地图×Agent档位实验统计"]];
overview.getRange("A1:H1").format = { fill: "#17365D", font: { bold: true, color: "#FFFFFF", size: 18 }, horizontalAlignment: "center" };
overview.getRange("A1:H1").format.rowHeight = 34;
overview.getRange("A3:B8").values = [
  ["快照项目", "数值"],
  ["本地记录", meta.local_rows],
  ["云端原记录", meta.cloud_original_rows],
  ["云端补充记录", meta.cloud_supplement_rows],
  ["云端合并记录", meta.cloud_combined_rows],
  ["严格键重复", `local=${meta.local_duplicate_keys}, cloud=${meta.cloud_duplicate_keys}`],
];
overview.getRange("A3:B3").format = { fill: "#4472C4", font: { bold: true, color: "#FFFFFF" } };
overview.getRange("A4:B8").format.borders = { preset: "inside", style: "thin", color: "#D9E2F3" };

overview.getRange("D3:H3").values = [["字段", "实际含义", "成功实例统计", "全部实例统计", "注意事项"]];
overview.getRange("D4:H7").values = [
  ["high_level_nodes", "诊断中的high_level_nodes_materialized，即实际物化的高层CT节点数", "ct_nodes_mean_success / median_success", "ct_nodes_mean_all / median_all", "超时实例是60秒终止时的截断计数"],
  ["high_level_splits", "高层冲突分裂次数", "ct_splits_mean_success", "未单列", "通常与CT节点数相关，但不是同一指标"],
  ["successful_wall", "仅成功实例运行时间", "均值与中位数", "—", "避免成功均值被超时直接污染"],
  ["PAR-2", "非成功记120秒，成功使用wall_seconds", "—", "par2_mean_completed", "当前单元格未满25条时只基于已完成记录"],
];
overview.getRange("D3:H3").format = { fill: "#4472C4", font: { bold: true, color: "#FFFFFF" }, wrapText: true };
overview.getRange("D4:H7").format = { wrapText: true, verticalAlignment: "top" };
overview.mergeCells("A10:H12");
overview.getRange("A10").values = [[
  "统计口径：每个地图×Agent档位×策略预期25条。completed显示快照中实际完成数，missing显示尚未完成数；success_rate_completed按已完成记录计算，success_rate_expected25以25为分母，适合看最终上限但在未完成单元格会偏低。CT节点主指标high_level_nodes已抽查：本地summary=455与对应diagnostics的high_level_nodes_materialized=455一致；Linux运行器也显式采用同一诊断字段。",
]];
overview.getRange("A10:H12").format = { fill: "#E2F0D9", font: { color: "#1F4E2C" }, wrapText: true, verticalAlignment: "center" };
overview.getRange("A:A").format.columnWidth = 24;
overview.getRange("B:B").format.columnWidth = 28;
overview.getRange("D:D").format.columnWidth = 24;
overview.getRange("E:H").format.columnWidth = 30;

const allSheet = wb.worksheets.add("全部详细统计");
allSheet.getRangeByIndexes(0, 0, full.length, full[0].length).values = full;
styleDataSheet(allSheet, full.length, full[0].length);
allSheet.getRange("K:L").format.numberFormat = "0.0%";
allSheet.getRange("M:P").format.numberFormat = "0.000";
allSheet.getRange("R:W").format.numberFormat = "#,##0.0";

const header = full[0];
const mapIdx = header.indexOf("map");
for (const [mapName, sheetName] of [
  ["maze-128-128-1", "maze"],
  ["random-32-32-20", "random"],
  ["room-64-64-8", "room"],
  ["warehouse-10-20-10-2-1", "warehouse"],
]) {
  const rows = [header, ...full.slice(1).filter((r) => r[mapIdx] === mapName)];
  const s = wb.worksheets.add(sheetName);
  s.getRangeByIndexes(0, 0, rows.length, rows[0].length).values = rows;
  styleDataSheet(s, rows.length, rows[0].length);
  s.getRange("K:L").format.numberFormat = "0.0%";
  s.getRange("M:P").format.numberFormat = "0.000";
  s.getRange("R:W").format.numberFormat = "#,##0.0";
  s.getRange("K2:K200").conditionalFormats.add("colorScale", {
    colors: ["#F8696B", "#FFEB84", "#63BE7B"], thresholds: ["min", "50%", "max"],
  });
}

addMatrixSheet("完成数矩阵", completed);
addMatrixSheet("成功数矩阵", success);
addMatrixSheet("成功率矩阵", rates, true);
const par2Sheet = addMatrixSheet("PAR2矩阵", par2);
par2Sheet.getRange("D2:H100").format.numberFormat = "0.0";
par2Sheet.getRange("D2:H100").conditionalFormats.add("colorScale", { colors: ["#63BE7B", "#FFEB84", "#F8696B"], thresholds: ["min", "50%", "max"] });
const ctSuccSheet = addMatrixSheet("CT节点_成功均值", ctSuccess);
ctSuccSheet.getRange("D2:H100").format.numberFormat = "#,##0.0";
const ctAllSheet = addMatrixSheet("CT节点_全部均值", ctAll);
ctAllSheet.getRange("D2:H100").format.numberFormat = "#,##0.0";
const compSheet = wb.worksheets.add("单元格完成度");
compSheet.getRangeByIndexes(0, 0, completeness.length, completeness[0].length).values = completeness;
styleDataSheet(compSheet, completeness.length, completeness[0].length);
compSheet.getRange("I2:I100").format.numberFormat = "0.0%";

const check = await wb.inspect({ kind: "table", sheetId: "总览与口径", range: "A1:H12", include: "values,formulas", tableMaxRows: 12, tableMaxCols: 8, maxChars: 6000 });
console.log(check.ndjson);
const errors = await wb.inspect({ kind: "match", searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A", options: { useRegex: true, maxResults: 200 }, summary: "formula error scan" });
console.log(errors.ndjson);

const qaDir = path.join(statsDir, "qa");
await fs.mkdir(qaDir, { recursive: true });
for (const [name, range] of [
  ["总览与口径", "A1:H12"], ["全部详细统计", "A1:W22"], ["maze", "A1:W22"],
  ["random", "A1:W22"], ["room", "A1:W22"], ["warehouse", "A1:W22"],
  ["完成数矩阵", "A1:H42"], ["成功数矩阵", "A1:H42"], ["成功率矩阵", "A1:H42"],
  ["PAR2矩阵", "A1:H42"], ["CT节点_成功均值", "A1:H42"], ["CT节点_全部均值", "A1:H42"],
  ["单元格完成度", "A1:I42"],
]) {
  const blob = await wb.render({ sheetName: name, range, scale: 1, format: "png" });
  await fs.writeFile(path.join(qaDir, `${name}.png`), new Uint8Array(await blob.arrayBuffer()));
}

await fs.mkdir(path.dirname(outputPath), { recursive: true });
const out = await SpreadsheetFile.exportXlsx(wb);
await out.save(outputPath);
