/// Curated static catalog of CLI models queried from the installed agent CLIs.
/// Update this file whenever new models are released for claude, codex,
/// antigravity (agy), or grok-build (grok).
class ModelPreset {
  final String id;
  final String label;

  const ModelPreset(this.id, this.label);
}

const Map<String, List<ModelPreset>> kAgentModelCatalog = {
  // Claude Code 2.1.332
  'claude': [
    ModelPreset('opus', 'Opus (latest alias)'),
    ModelPreset('sonnet', 'Sonnet (latest alias)'),
    ModelPreset('haiku', 'Haiku (latest alias)'),
    ModelPreset('fable', 'Fable (latest alias)'),
    ModelPreset('opusplan', 'OpusPlan (Opus plan / Sonnet exec)'),
    ModelPreset('claude-fable-5-2', 'Claude Fable 5.2'),
    ModelPreset('claude-opus-5-5', 'Claude Opus 5.5'),
    ModelPreset('claude-sonnet-5-5', 'Claude Sonnet 5.5'),
    ModelPreset('claude-haiku-5-5', 'Claude Haiku 5.5'),
    ModelPreset('opus[1m]', 'Opus [1M context]'),
    ModelPreset('sonnet[1m]', 'Sonnet [1M context]'),
  ],

  // Codex CLI 0.174.0 (Astra / Sol / Terra / Luna tiers + local cache)
  'codex': [
    ModelPreset('gpt-6.3-astra', 'GPT-6.3-Astra'),
    ModelPreset('gpt-6.2-astra', 'GPT-6.2-Astra'),
    ModelPreset('gpt-6-astra', 'GPT-6-Astra'),
    ModelPreset('gpt-6.2-sol', 'GPT-6.2-Sol'),
    ModelPreset('gpt-6.1-sol', 'GPT-6.1-Sol'),
    ModelPreset('gpt-6-sol', 'GPT-6-Sol'),
    ModelPreset('gpt-5.6-sol', 'GPT-5.6-Sol'),
    ModelPreset('gpt-6.1-terra', 'GPT-6.1-Terra'),
    ModelPreset('gpt-5.6-terra', 'GPT-5.6-Terra'),
    ModelPreset('gpt-6-luna', 'GPT-6-Luna'),
    ModelPreset('gpt-5.6-luna', 'GPT-5.6-Luna'),
    ModelPreset('gpt-reserve', 'GPT-Reserve'),
    ModelPreset('codex-auto-review', 'Codex Auto Review'),
  ],

  // Antigravity CLI (agy 1.5.27 — `agy models`)
  'antigravity': [
    ModelPreset('gemini-4-neon-high', 'Gemini 4 Neon (High)'),
    ModelPreset('gemini-4-neon-xhigh', 'Gemini 4 Neon (XHigh)'),
    ModelPreset('gemini-4-neon-medium', 'Gemini 4 Neon (Medium)'),
    ModelPreset('gemini-4-neon-low', 'Gemini 4 Neon (Low)'),
    ModelPreset('gemini-4-carbon-high', 'Gemini 4 Carbon (High)'),
    ModelPreset('gemini-4-carbon-medium', 'Gemini 4 Carbon (Medium)'),
    ModelPreset('gemini-4-carbon-low', 'Gemini 4 Carbon (Low)'),
    ModelPreset('gemini-4-hydrogen-high', 'Gemini 4 Hydrogen (High)'),
    ModelPreset('gemini-4-hydrogen-xhigh', 'Gemini 4 Hydrogen (XHigh)'),
    ModelPreset('gemini-4-hydrogen-medium', 'Gemini 4 Hydrogen (Medium)'),
    ModelPreset('gemini-4-hydrogen-low', 'Gemini 4 Hydrogen (Low)'),
    ModelPreset('gemini-pro-orchestrator-neon', 'Orchestrator (Neon)'),
    ModelPreset('gemini-pro-orchestrator', 'Orchestrator (Carbon)'),
    ModelPreset('gemini-pro-orchestrator-argon', 'Orchestrator (Argon)'),
    ModelPreset('claude-opus-5-5-high', 'Claude Opus 5.5 (High)'),
    ModelPreset('claude-opus-5-5-medium', 'Claude Opus 5.5 (Medium)'),
    ModelPreset('claude-opus-5-5-low', 'Claude Opus 5.5 (Low)'),
    ModelPreset('claude-sonnet-5-5-high', 'Claude Sonnet 5.5 (High)'),
    ModelPreset('claude-sonnet-5-5-medium', 'Claude Sonnet 5.5 (Medium)'),
    ModelPreset('claude-sonnet-5-5-low', 'Claude Sonnet 5.5 (Low)'),
  ],

  // Grok Build CLI (grok 1.0.100 — `grok models`)
  'grok-build': [
    ModelPreset('grok-4.6', 'Grok 4.6 (default)'),
    ModelPreset('grok-4.5', 'Grok 4.5'),
  ],
};

String _normalizeAgentKey(String agent) {
  final lower = agent.trim().toLowerCase();
  switch (lower) {
    case 'claude-code':
      return 'claude';
    case 'agy':
      return 'antigravity';
    case 'grok':
    case 'grok_build':
      return 'grok-build';
    default:
      return lower;
  }
}

List<ModelPreset> modelPresetsForAgent(String agent) {
  return kAgentModelCatalog[_normalizeAgentKey(agent)] ?? const [];
}

List<String> modelPresetIdsForAgent(String agent) {
  return [for (final p in modelPresetsForAgent(agent)) p.id];
}

String modelDisplayLabel(String agent, String modelId) {
  for (final p in modelPresetsForAgent(agent)) {
    if (p.id == modelId) return p.label;
  }
  return modelId;
}

List<String> effortOptionsForAgent(String agent) {
  if (_normalizeAgentKey(agent) == 'codex') {
    return const ['', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'];
  }
  return const ['', 'low', 'medium', 'high', 'xhigh', 'max'];
}
