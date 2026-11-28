#!/usr/bin/env node
/**
 * index-generator.js — Correspondence Index Generator
 *
 * Generates/updates a section index for an agent's correspondence file.
 * Run after each write or append to keep the index current.
 *
 * Usage:  node index-generator.js <correspondence-file-path>
 * Output: Creates/updates {basename}.index.md alongside the correspondence file
 *
 * Features:
 * - Extracts all ## headers with line ranges
 * - Preserves timestamps from previous index entries (append-only correspondence
 *   means earlier sections never change position)
 * - New entries get the machine's local time with its UTC offset (YYYY-MM-DDTHH:MM±HH:MM);
 *   earlier entries keep the text they were written with
 * - Reports total line count and latest section for orchestrator awareness
 * - Code-block aware (ignores ## inside fenced code blocks)
 *
 * Edited by: Principal-Opus 2026-11-22T22:12-06:00 - local time with its UTC offset from the machine clock,
 *   not a hard-coded America/Chicago without an offset (/sub-datetime-protocol)
 */

const fs = require('fs');
const path = require('path');

// --- Local timestamp with UTC offset, from the machine clock ---

function getLocalTimestamp(d = new Date()) {
  const p2 = (n) => String(n).padStart(2, '0');
  const off = -d.getTimezoneOffset(); // minutes east of UTC
  const sign = off >= 0 ? '+' : '-';
  const abs = Math.abs(off);
  return (
    `${d.getFullYear()}-${p2(d.getMonth() + 1)}-${p2(d.getDate())}` +
    `T${p2(d.getHours())}:${p2(d.getMinutes())}` +
    `${sign}${p2(Math.floor(abs / 60))}:${p2(abs % 60)}`
  );
}

// --- Parse arguments ---

const filePath = process.argv[2];
if (!filePath) {
  console.error('Usage: node index-generator.js <correspondence-file>');
  process.exit(1);
}

if (!fs.existsSync(filePath)) {
  console.error(`File not found: ${filePath}`);
  process.exit(1);
}

// --- Read correspondence file ---

const content = fs.readFileSync(filePath, 'utf-8');
const lines = content.split('\n');
const totalLines = lines.length;

// --- Extract ## headers (code-block aware) ---

const headers = [];
let inCodeBlock = false;

for (let i = 0; i < totalLines; i++) {
  if (lines[i].match(/^```/)) {
    inCodeBlock = !inCodeBlock;
    continue;
  }
  if (!inCodeBlock && lines[i].match(/^##\s+/)) {
    headers.push({
      line: i + 1,
      title: lines[i].replace(/^##\s+/, '').trim(),
    });
  }
}

// --- Calculate line ranges (each section runs to the line before the next) ---

for (let i = 0; i < headers.length; i++) {
  headers[i].endLine =
    i + 1 < headers.length ? headers[i + 1].line - 1 : totalLines;
}

// --- Load existing index to preserve timestamps ---

const dir = path.dirname(filePath);
const base = path.basename(filePath, '.md');
const indexPath = path.join(dir, `${base}.index.md`);

const existingTS = new Map();
if (fs.existsSync(indexPath)) {
  const idx = fs.readFileSync(indexPath, 'utf-8');
  for (const row of idx.split('\n')) {
    // Match table rows: | lines | title | timestamp |, the timestamp with or without its offset
    const m = row.match(
      /^\|\s*[\d-]+\s*\|\s*(.+?)\s*\|\s*(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?:[+-]\d{2}:\d{2}|Z)?)\s*\|$/
    );
    if (m) existingTS.set(m[1].trim(), m[2].trim());
  }
}

// --- Build index entries ---

const now = getLocalTimestamp();
const entries = headers.map((h) => ({
  lines: `${h.line}-${h.endLine}`,
  title: h.title,
  timestamp: existingTS.get(h.title) || now,
}));

// --- Write index file ---

const output = [
  `# Index: ${base}`,
  `Last Updated: ${now}`,
  `Total Lines: ${totalLines}`,
  '',
  '| Lines | Section | Added |',
  '|-------|---------|-------|',
  ...entries.map((e) => `| ${e.lines} | ${e.title} | ${e.timestamp} |`),
  '',
].join('\n');

fs.writeFileSync(indexPath, output);

// --- Console output for A2A awareness ---

console.log(`Index: ${indexPath}`);
console.log(`Sections: ${entries.length} | Total lines: ${totalLines}`);
if (entries.length > 0) {
  const last = entries[entries.length - 1];
  console.log(`Latest: "${last.title}" at lines ${last.lines}`);
}
