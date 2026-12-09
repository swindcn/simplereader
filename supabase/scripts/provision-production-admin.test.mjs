import assert from 'node:assert/strict';
import {PRODUCTION_REF, validateProductionTarget} from './provision-production-admin.mjs';
assert.equal(validateProductionTarget(PRODUCTION_REF), 'nzksxspznpkquybprqms');
assert.throws(() => validateProductionTarget('txjgilxfwoxwplwrtgvj'), /explicit_production/);
assert.throws(() => validateProductionTarget(undefined), /explicit_production/);
console.log('Production administrator target guard verified');
