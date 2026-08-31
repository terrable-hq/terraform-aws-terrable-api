// Test-only assertion over `terraform show -json`; never edits state or the plan.
// Stock Floci 1.7.0 / AWS provider 6.57.1: apply succeeds, but these two read-back
// shapes recur on refreshed plans even after re-applying. Keep the emulator and
// production module unchanged; this proves "no unexpected drift", NOT zero drift.
// Remove exemptions after the complete lifecycle passes a normal empty plan:
// https://github.com/terrable-hq/terraform-aws-terrable-api/issues/3
const { readFileSync } = require('node:fs');
const { isDeepStrictEqual: equal } = require('node:util');

const hasUnknown = value => value === true || (value && typeof value === 'object'
  && Object.values(value).some(hasUnknown));

try {
  const plan = JSON.parse(readFileSync(0, 'utf8'));
  if (!/^1\./.test(plan.format_version) || plan.errored !== false
      || plan.complete !== true || !Array.isArray(plan.resource_changes)) {
    throw new Error('Invalid or incomplete Terraform plan');
  }

  let exceptions = 0;
  for (const resource of plan.resource_changes) {
    const { actions, before, after, after_unknown } = resource.change;
    if (equal(actions, ['no-op'])) continue;

    let field;
    // Floci omits timeoutInMillis from integration responses. The provider reads
    // zero, then plans its 29000ms default again. Only the three fixture routes
    // and this exact transition are exempt; configured timeout changes must fail.
    if (resource.type === 'aws_api_gateway_integration'
        && /^module\.subject_v1\.aws_api_gateway_integration\.routes\["(GET|POST|PUT) \/"\]$/.test(resource.address)
        && before?.timeout_milliseconds === 0 && after?.timeout_milliseconds === 29000) {
      field = 'timeout_milliseconds';
    } else if (resource.type === 'aws_lambda_function'
        && ['module.subject_v1.aws_lambda_function.handlers["TestHandler"]',
          'module.subject.aws_lambda_function.handlers["TestHandler"]'].includes(resource.address)
        && equal(before?.environment, [{ variables: null }]) && equal(after?.environment, [])) {
      // Floci emits Environment:{} when no variables were configured. The AWS
      // provider records an empty block and plans to remove it. This is NOT an
      // exemption for adding/removing real variables or any other empty shape.
      field = 'environment';
    }

    // Accept only the exact value transition, with every other attribute equal.
    // Never exempt a whole resource, a replacement, or an unknown planned value.
    if (!field || resource.mode !== 'managed' || !equal(actions, ['update'])
        || hasUnknown(after_unknown) || !equal({ ...before, [field]: after[field] }, after)) {
      throw new Error(`Unexpected drift: ${resource.address} (${actions.join(', ')})`);
    }
    console.log(`KNOWN FLOCI LIMITATION: ${resource.address}.${field}: ${JSON.stringify(before[field])} -> ${JSON.stringify(after[field])}`);
    exceptions++;
  }

  for (const [name, change] of Object.entries(plan.output_changes || {})) {
    if (!equal(change.actions, ['no-op'])) throw new Error(`Unexpected output change: ${name}`);
  }
  console.log(exceptions ? `PASS: No unexpected drift (${exceptions} known Floci read-back differences).` : 'PASS: No changes.');
} catch (error) {
  console.error(`Invalid or unexpected Terraform plan: ${error.message}`);
  process.exitCode = 1;
}
