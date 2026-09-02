const runtimeRequire = eval("require");
const { IAMClient, SimulatePrincipalPolicyCommand } = runtimeRequire("@aws-sdk/client-iam");

const iam = new IAMClient({ endpoint: "http://floci:4566" });

async function isAllowed(roleArn, action) {
  const response = await iam.send(new SimulatePrincipalPolicyCommand({
    PolicySourceArn: roleArn,
    ActionNames: [action],
    ResourceArns: ["*"],
  }));
  return response.EvaluationResults?.[0]?.EvalDecision === "allowed";
}

exports.handler = async function handler() {
  const functionName = process.env.AWS_LAMBDA_FUNCTION_NAME;
  const handlerName = functionName.split("-").at(-1);
  const roleArn = `arn:aws:iam::000000000000:role/${functionName}`;
  const actions = {
    globalManaged: "ssm:GetParameter",
    globalInline: "secretsmanager:GetSecretValue",
    oneManaged: "dynamodb:GetItem",
    twoManaged: "sqs:ReceiveMessage",
    oneInline: "kms:Decrypt",
    combinedInline: "sns:Publish",
  };

  const access = Object.fromEntries(await Promise.all(
    Object.entries(actions).map(async ([name, action]) => [name, await isAllowed(roleArn, action)]),
  ));
  const environment = {
    globalOnly: process.env.GLOBAL_ONLY,
    handlerOnly: process.env.HANDLER_ONLY,
    overridden: process.env.OVERRIDDEN,
  };

  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ handler: handlerName, access, environment }),
  };
};
