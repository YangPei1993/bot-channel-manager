const closeBeforeDeadlineMs = 15_000;
const contentLimit = 20_480;

export function scheduleWecomStreamClose(reply, windowMs) {
  const delay = Math.max(0, reply.startedAt + windowMs - closeBeforeDeadlineMs - Date.now());
  return setTimeout(() => {
    if (!reply.finished) void closeWecomStream(reply, "仍在处理。完成后会另发完整回复。");
  }, delay).unref();
}

export function closeWecomStream(reply, note) {
  if (reply.previewClosed) return reply.previewClosed;
  if (!reply.placeholderSent) return;

  // 停止在旧气泡发送增量，并让最终回复等到收尾帧发出后再另行发送。
  reply.placeholderSent = false;
  reply.cancelPendingFlush();
  const previous = reply.lastSentContent.trim();
  const withPreview = previous ? previous + "\n\n" + note : note;
  const content = Buffer.byteLength(withPreview) <= contentLimit ? withPreview : note;
  reply.previewClosed = Promise.resolve().then(() =>
    reply.transport.sendStreamFrame(reply.msg.replyContext.reqId, reply.streamId, content, true)
  ).then(
    () => reply.log.info("企微流式气泡已收尾。"),
    () => reply.log.warn("企微流式气泡收尾失败，最终回复将单独发送。")
  );
  return reply.previewClosed;
}
