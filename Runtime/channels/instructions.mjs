export function withChannelInstructions(instructions, prompt) {
  const markdown = typeof instructions === "string" ? instructions.trim() : "";
  if (!markdown) return prompt;

  const message = prompt.split(/\r\n|\n|\r/u).map(line => "> " + line).join("\n");
  return [
    "按照管理员为此渠道设置的角色和行为规则处理下面的用户消息。",
    "",
    "## 渠道提示词",
    markdown,
    "",
    "## 用户消息",
    message
  ].join("\n");
}
