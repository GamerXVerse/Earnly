import { practiceHandler } from "../../lib/handlers.js";
import { production } from "../../lib/production.js";

export default { fetch: practiceHandler("challenge", production) };
