export function wecomCommandPrompt(prompt, chatType) {
  if (chatType !== "group") return prompt;
  const command = /^([@＠][^/\r\n]+)\s+\/new$/u.exec(prompt.trim());
  if (!command) return prompt;

  const mentions = command[1].slice(1).split(/[@＠]/u);
  // 企微把显示名和命令放在同一段文本里，显示名本身可以带空格。
  return mentions.every(name => /^\S/u.test(name)) ? "/new" : prompt;
}
