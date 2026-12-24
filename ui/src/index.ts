// Config validation must run first — before any other imports.
import { config } from './config';

export { config };
export type { Config } from './config';
export { default as PrecisionFintech } from '../components/PrecisionFintech';
export type {
	PrecisionFintechProps,
	PrecisionFintechMetric,
	PrecisionFintechPosition,
} from '../components/PrecisionFintech';

/*
 * UI Component Export Checklist
 * -----------------------------
 * When adding or renaming a public component or hook, verify that it is
 * re-exported from this barrel file and documented alongside its types.
 *
 * Public components:
 *   [x] PrecisionFintech (default export from ../components/PrecisionFintech)
 *   [x] PrecisionFintechProps
 *   [x] PrecisionFintechMetric
 *   [x] PrecisionFintechPosition
 *
 * Public hooks:
 *   (none currently exported from this barrel)
 *
 * Steps for a new or renamed public component:
 *   1. Export the component (named or default) from this file.
 *   2. Export its public prop and supporting types with `export type`.
 *   3. Add a focused test or story covering the component's public surface.
 *   4. Run the UI type-check and the narrow Jest target for the component.
 *   5. Inspect the rendered state at desktop and mobile widths.
 */