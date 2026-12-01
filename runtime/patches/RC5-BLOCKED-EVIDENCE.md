# rc.5 剩余阻塞：精确失败点与有序前置状态

## `companion-screen-piai-image.diff`
* 文件 `node_modules/@deepseek-ai/dsh-llm-pi-ai/lib/index.js`，共 7 个 hunk，失败 hunk：4, 5

失败 hunk 4 的 OLD 块（须在文件中恰好出现一次）：
```
						reason
					});
				};
				const context = attachments === void 0 ? toPiContext(request, void 0, onReplayDegrade, updates.systemPromptUpdate === "in-history") : await toPiContext({
					...request,
					signal: watchdog.signal
				}, {
```

期望的 NEW 块：
```
						reason
					});
				};
				const context = screenContext ?? (attachments === void 0 ? toPiContext(request, void 0, onReplayDegrade, updates.systemPromptUpdate === "in-history") : await toPiContext({
					...request,
					signal: watchdog.signal
				}, {
```

有序前置状态（同文件当前内容，从该锚点附近截取）：
```
witch (block.type) {
				case "text": return {
					type: "text",
					...block.textSignature === void 0 ? {} : { textSignature: block.textSignature }
				};
				case "thinking": return {
					type: "reasoning",
					...block.thinkingSignature === void 0 ? {} : { thinkingSignature: block.thinkingSignature },
					...block.redacted === void 0 ? {} : { redacted: block.redacted }
				};
				case "toolCall": return {
					type: "tool-call",
					...block.thoughtSignature === void 0 ? {} : { thoughtSignature: block.thoughtSignature },
					...block.namespace === void 0 ? {} : { namespace: block.nam```

失败 hunk 5 的 OLD 块（须在文件中恰好出现一次）：
```
						maxPixels: profile.requestImagePixelBudget,
						maxBytes: profile.requestImageMaxBytes
					}
				}, onReplayDegrade, updates.systemPromptUpdate === "in-history");
				if (model.api === "openai-completions") for (const message of context.messages) {
					if (message.role === "assistant") {
						for (const block of message.content) if (block.type === "toolCall" && block.name === "") block.name = "unknown";
```

期望的 NEW 块：
```
						maxPixels: profile.requestImagePixelBudget,
						maxBytes: profile.requestImageMaxBytes
					}
				}, onReplayDegrade, updates.systemPromptUpdate === "in-history"));
				if (model.api === "openai-completions") for (const message of context.messages) {
					if (message.role === "assistant") {
						for (const block of message.content) if (block.type === "toolCall" && block.name === "") block.name = "unknown";
```

有序前置状态（同文件当前内容，从该锚点附近截取）：
```
t(provider, model, image) {
		const snapshot = this.current();
		this.modelOf(snapshot, provider, model);
		const profile = this.profileOf(snapshot, provider);
		return requestImageTarget(image, {
			maxPixels: profile.requestImagePixelBudget,
			maxBytes: profile.requestImageMaxBytes
		});
	}
	/**
	* The snapshot for the current profiles. Resolution memoizes its result, so
	* an unchanged configuration is recognized by identity; a changed one gets a
	* brand-new collection, leaving any snapshot an operation already captured
	* untouched for as long as that operation holds it.
	*/
	current() {```

## `companion-agent-model-call.diff`
* 文件 `node_modules/@deepseek-ai/dsh-llm/lib/index.js`，共 5 个 hunk，失败 hunk：3, 4

失败 hunk 3 的 OLD 块（须在文件中恰好出现一次）：
```
			guard();
			const info = this.normalizeModelInfo(registration, config.model, adapterCall.model);
			const resolved = deepFreeze(structuredClone(this.resolveCallWithInfo(config, info).config));
			let used = false;
			return Object.freeze({
				config: resolved, capability, contextWindow: info.context?.contextWindow ?? null,
				stream: ({ system, input, screenImage }) => {
					if (used) throw new LlmError("An auxiliary handle can only be dispatched once", "INVALID_PREPARED_CALL");
					if (typeof system !== "string" || typeof input !== "string") throw new LlmError("Auxiliary requests require plain text", "INVALID_PREPARED_CALL");
					if (screenImage !== void 0 && (registration.adapter.dshGoCompanionScreenImage !== true ||
						!observed && typeof adapterCall.companionScreen?.stream !== "function" ||
						info.inputModalities?.includes("image") !== true)) throw new LlmError("Selected auxiliary model cannot receive screen images", "UNSUPPORTED_CONTENT");
```

期望的 NEW 块：
```
			guard();
			const info = this.normalizeModelInfo(registration, config.model, adapterCall.model);
			const resolved = deepFreeze(structuredClone(this.resolveCallWithInfo(config, info).config));
			let used = false, agentMessage;
			return Object.freeze({
				config: resolved, capability, contextWindow: info.context?.contextWindow ?? null,
				// Complete content stays in this captured request, never its receipt.
				get agentMessage() { return agentMessage; },
				stream: ({ system, input, messages, tools, screenImage }) => {
					if (used) throw new LlmError("An auxiliary handle can only be dispatched once", "INVALID_PREPARED_CALL");
					const agent = messages !== void 0 || tools !== void 0;
					if (typeof system !== "string" || (agent
						? !Array.isArray(messages) || !Array.isArray(tools) || input !== void 0 || screenImage !== void 0
						: typeof input !== "string")) throw new LlmError(agent ? "Invalid auxiliary Agent input" : "Auxiliary requests require plain text", "INVALID_PREPARED_CALL");
					if (screenImage !== void 0 && (registration.adapter.dshGoCompanionScreenImage !== true ||
						!observed && typeof adapterCall.companionScreen?.stream !== "function" ||
						info.inputModalities?.includes("image") !== true)) throw new LlmError("Selected auxiliary model cannot receive screen images", "UNSUPPORTED_CONTENT");
```

有序前置状态（同文件当前内容，从该锚点附近截取）：
```
.throwIfAborted();
				if (this.adapters.get(config.provider) !== registration) throw new LlmError("Auxiliary provider registration changed", "COMPANION_AUXILIARY_STALE");
				const result = observer.guard();
				if (result != null && typeof result.then === "function") throw new LlmError("Auxiliary dispatch guard must be synchronous", "INVALID_PREPARED_CALL");
			};
			guard();
			const observed = capability.physicalDispatch === "fetch-invoked";
			const adapterCall = observed
				? await registration.adapter.prepareCompanionAuxiliaryCall(config.provider, config.model, signal, { guard, observe```

失败 hunk 4 的 OLD 块（须在文件中恰好出现一次）：
```
					guard();
					// Construct only model input; never serialize credentials, signal,
					// callbacks or the adapter connection into an input estimate.
					const request = deepFreeze({ system, messages: [{ role: "user", content: [{ type: "text", text: input }] }] });
					if (screenImage !== void 0 && !observed) return adapterCall.companionScreen.stream(
						Object.freeze({ ...resolved, ...request, ...signal === void 0 ? {} : { signal } }),
						transientImage, { guard, observe: observer.observe, checkRequest: observer.checkRequest });
```

期望的 NEW 块：
```
					guard();
					// Construct only model input; never serialize credentials, signal,
					// callbacks or the adapter connection into an input estimate.
					const request = deepFreeze(agent ? structuredClone({ system, messages, tools })
						: { system, messages: [{ role: "user", content: [{ type: "text", text: input }] }] });
					if (screenImage !== void 0 && !observed) return adapterCall.companionScreen.stream(
						Object.freeze({ ...resolved, ...request, ...signal === void 0 ? {} : { signal } }),
						transientImage, { guard, observe: observer.observe, checkRequest: observer.checkRequest });
```

有序前置状态（同文件当前内容，从该锚点附近截取）：
```
.throwIfAborted();
				if (this.adapters.get(config.provider) !== registration) throw new LlmError("Auxiliary provider registration changed", "COMPANION_AUXILIARY_STALE");
				const result = observer.guard();
				if (result != null && typeof result.then === "function") throw new LlmError("Auxiliary dispatch guard must be synchronous", "INVALID_PREPARED_CALL");
			};
			guard();
			const observed = capability.physicalDispatch === "fetch-invoked";
			const adapterCall = observed
				? await registration.adapter.prepareCompanionAuxiliaryCall(config.provider, config.model, signal, { guard, observe```
