import { invoke } from "@tauri-apps/api/core";
import { entries, type HistoryWord, type Source } from "../practice/history.ts";

export async function practiceHistory(source: Source) {
    return entries(await invoke<HistoryWord[]>("practice_history", {source}));
}
