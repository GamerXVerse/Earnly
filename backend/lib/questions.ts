export const recipes = [
  "linear", "slope", "system", "evaluate", "quadratic", "exponential",
  "percent", "mean", "probability", "area", "circle", "similarity", "trigonometry",
] as const;

export type Recipe = typeof recipes[number];
export type Candidate = { recipe: Recipe; a: number; b: number };

export function object(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function exact(value: unknown, keys: string[]): value is Record<string, unknown> {
  return object(value) && Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key));
}

export function recipeList(value: unknown): value is Recipe[] {
  return Array.isArray(value) && value.length >= 1 && value.length <= 3
    && new Set(value).size === value.length && value.every(item => recipes.includes(item));
}

export function candidates(value: unknown, targets: Recipe[]): Candidate[] | null {
  if (!exact(value, ["candidates"]) || !Array.isArray(value.candidates)
      || value.candidates.length !== targets.length) return null;
  const found = new Set<unknown>();
  const result: Candidate[] = [];
  for (const entry of value.candidates) {
    if (!exact(entry, ["recipe", "a", "b"])) return null;
    const { recipe, a, b } = entry;
    if (!targets.includes(recipe as Recipe) || found.has(recipe)
        || typeof a !== "number" || !Number.isInteger(a) || a < 12 || a > 40
        || typeof b !== "number" || !Number.isInteger(b) || b < 12 || b > 40) return null;
    found.add(recipe);
    result.push({ recipe: recipe as Recipe, a, b });
  }
  return result;
}

export const structuredOutput = {
  type: "json_schema",
  json_schema: {
    name: "earnly_sat_candidates_v1",
    strict: true,
    schema: {
      type: "object", additionalProperties: false, required: ["candidates"],
      properties: {
        candidates: {
          type: "array",
          items: {
            type: "object", additionalProperties: false, required: ["recipe", "a", "b"],
            properties: {
              recipe: { type: "string", enum: recipes },
              a: { type: "integer" }, b: { type: "integer" },
            },
          },
        },
      },
    },
  },
} as const;
