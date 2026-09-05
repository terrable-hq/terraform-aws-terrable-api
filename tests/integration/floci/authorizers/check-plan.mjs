import { readFileSync } from 'node:fs';
import { isDeepStrictEqual } from 'node:util';
const plan = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const changes = (plan.resource_changes ?? []).filter(r => !['no-op', 'read'].includes(r.change.actions.join(',')));
for (const resource of changes) {
  const { before, after, actions } = resource.change;
  if (!/^module\.subject\.aws_api_gateway_integration\.routes\["[A-Z]+ \/"\]$/.test(resource.address) ||
      actions.join(',') !== 'update' || before?.timeout_milliseconds !== 0 || after?.timeout_milliseconds !== 29000 ||
      !isDeepStrictEqual({ ...before, timeout_milliseconds: 29000 }, after)) {
    throw new Error(`Unexpected Floci drift: ${resource.address}`);
  }
}
console.log(changes.length ? `KNOWN EMULATOR GAP: ${changes.length} REST integration timeout read-backs differ (0 versus AWS default 29000); no other drift. Strict no-drift acceptance remains on AWS.` : 'PASS: no drift');
