import { practiceHandler } from "../../lib/handlers.ts";
import { production } from "../../lib/production.ts";

export default { fetch: practiceHandler("challenge", production) };
