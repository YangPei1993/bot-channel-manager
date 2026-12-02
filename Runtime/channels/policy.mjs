export function pausedReply(value) {
  return (typeof value === "string" ? value.trim() : "") || "当前机器人已暂停 AI 回复，请稍后再试。";
}
