// Display guardrails only. Never rewrite measurements or grade technique.
bool reviewTiming(double? value) =>
    value == null || !value.isFinite || value < 1 || value > 5;
String tempoLabel(double? value) =>
    reviewTiming(value) ? 'Check timing' : '${value!.toStringAsFixed(1)} : 1';
