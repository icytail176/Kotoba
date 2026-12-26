import { invoke } from "@tauri-apps/api/core";
import type { StudyService } from "../study/types.ts";
export const studyService: StudyService = {
    availability: bookId => invoke("study_availability", { bookId }),
    start: (bookId, mode, newLimit, reviewLimit, replace) => invoke("study_start", { bookId, mode, newLimit, reviewLimit, replace }),
    notice: () => invoke("study_notice"),
    resume: ticket => invoke("study_resume", { ticket }),
    discard: ticket => invoke("study_discard", { ticket, confirmed: true }),
    step: (ticket, action) => invoke("study_step", { ticket, action }),
    favorite: (wordId, expected) => invoke("study_favorite", { wordId, expected }),
};
