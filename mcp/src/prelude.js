// Loaded before the compiled Dart: dart2js looks for `self.scheduleImmediate`
// to run its async steps. Without it, every `await` waits for a timer.
globalThis.self ??= globalThis;
globalThis.scheduleImmediate ??= (callback) => queueMicrotask(callback);

// gzip for the app's compressed summaries, with the runtime's own
// DecompressionStream: native code, so it costs the Worker almost no CPU.
globalThis.budgetInflate ??= async (bytes) =>
  new Uint8Array(
    await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer(),
  );
