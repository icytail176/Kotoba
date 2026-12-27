import { readFileSync } from "node:fs";
import { dailyPlan, newCount } from "../src/lib/study/daily.ts";

const [data, settings] = JSON.parse(readFileSync(0, "utf8"));
process.stdout.write(JSON.stringify(newCount(dailyPlan(data, null, settings))));
