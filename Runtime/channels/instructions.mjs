import { createHash } from "node:crypto";

export function withChannelInstructions(instructions, prompt) {
  const markdown = typeof instructions === "string" ? instructions.trim() : "";
  if (!markdown) return prompt;

  const message = prompt.split(/\r\n|\n|\r/u).map(line => "> " + line).join("\n");
  return [
    "按照管理员为此渠道设置的最新角色和行为规则处理下面的用户消息。",
    "",
    "## 渠道提示词",
    markdown,
    "",
    "## 用户消息",
    message
  ].join("\n");
}

export function prepareSessionPrompt(instructions, prompt, appliedRevision) {
  const markdown = typeof instructions === "string" ? instructions.trim() : "";
  const revision = markdown ? createHash("sha256").update(markdown).digest("hex") : "";
  if (revision === appliedRevision || (!markdown && !appliedRevision)) return { prompt };

  const update = markdown || "渠道管理员已清空渠道提示词，请停止沿用此前由渠道提示词设定的角色、行为规则和回复格式。";
  return { prompt: withChannelInstructions(update, prompt), revision };
}
