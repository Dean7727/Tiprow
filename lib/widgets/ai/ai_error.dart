// Human-facing error card for the AI dialog.
//
// Turns a typed [AiError] from `ai_service.dart` into:
//   - A short, non-technical headline.
//   - An optional disclosure row with the raw provider message.
//   - A single CTA button with the right action (open settings, retry, etc).
//
// Never print provider secrets (x-api-key, Bearer tokens, setup tokens)
// — the sanitizer here scrubs common shapes before rendering.

import 'package:flutter/material.dart';
import '../../services/ai_service.dart';
import '../ui/app_ui.dart' as ui;

enum AiErrorLocale { en, zhTW }

enum AiErrorAction { openSettings, retry, openBilling }

class AiErrorInfo {
  final String headline;
  final String actionLabel;
  final AiErrorAction action;
  final String? billingUrl;

  const AiErrorInfo({
    required this.headline,
    required this.actionLabel,
    required this.action,
    this.billingUrl,
  });
}

/// Resolve an [AiError] into a renderable [AiErrorInfo].
AiErrorInfo describeAiError(AiError err, AiErrorLocale locale) {
  final provider = _prettyProvider(err.provider);

  // Pretty headline per locale per class.
  String h;
  String cta;
  AiErrorAction act;
  String? billing;

  if (err is AiAuthError) {
    h = locale == AiErrorLocale.zhTW
        ? '你的 $provider API Key 無效或已過期。'
        : 'Your $provider API key is invalid or expired.';
    cta = locale == AiErrorLocale.zhTW ? '打開 AI 設定' : 'Open AI settings';
    act = AiErrorAction.openSettings;
  } else if (err is AiRateLimitError) {
    h = locale == AiErrorLocale.zhTW
        ? '$provider 正在限制你的請求速率，稍後再試。'
        : '$provider is rate-limiting you. Wait a moment and try again.';
    cta = locale == AiErrorLocale.zhTW ? '重試' : 'Retry';
    act = AiErrorAction.retry;
  } else if (err is AiQuotaError) {
    h = locale == AiErrorLocale.zhTW
        ? '你的 $provider 帳戶已用盡配額。'
        : 'Your $provider account is out of quota.';
    cta = locale == AiErrorLocale.zhTW ? '打開 $provider' : 'Open $provider';
    act = AiErrorAction.openBilling;
    billing = _billingUrl(err.provider);
  } else if (err is AiNetworkError) {
    h = locale == AiErrorLocale.zhTW
        ? '無法連線到 $provider，請檢查網路。'
        : "Can't reach $provider. Check your connection.";
    cta = locale == AiErrorLocale.zhTW ? '重試' : 'Retry';
    act = AiErrorAction.retry;
  } else if (err is AiTimeoutError) {
    h = locale == AiErrorLocale.zhTW ? '模型回應太慢。' : 'The model took too long to respond.';
    cta = locale == AiErrorLocale.zhTW ? '重試' : 'Retry';
    act = AiErrorAction.retry;
  } else if (err is AiServerError) {
    h = locale == AiErrorLocale.zhTW
        ? '$provider 發生問題 (HTTP ${err.statusCode ?? 500})，稍後再試。'
        : '$provider is having issues (HTTP ${err.statusCode ?? 500}). Try again shortly.';
    cta = locale == AiErrorLocale.zhTW ? '重試' : 'Retry';
    act = AiErrorAction.retry;
  } else {
    h = locale == AiErrorLocale.zhTW ? '發生未知錯誤。' : 'Something went wrong.';
    cta = locale == AiErrorLocale.zhTW ? '打開 AI 設定' : 'Open AI settings';
    act = AiErrorAction.openSettings;
  }

  return AiErrorInfo(
    headline: h,
    actionLabel: cta,
    action: act,
    billingUrl: billing,
  );
}

String _prettyProvider(String raw) {
  switch (raw) {
    case 'anthropic':
      return 'Anthropic';
    case 'openai':
      return 'OpenAI';
    case 'gemini':
      return 'Gemini';
    case 'ollama':
      return 'Ollama';
    default:
      return raw;
  }
}

String? _billingUrl(String raw) {
  switch (raw) {
    case 'anthropic':
      return 'https://console.anthropic.com/settings/billing';
    case 'openai':
      return 'https://platform.openai.com/account/billing';
    case 'gemini':
      return 'https://aistudio.google.com/app/billing';
    default:
      return null;
  }
}

/// Scrub obvious secrets out of a raw provider payload before showing it
/// in the "Details" disclosure. Defense in depth: even if a provider body
/// echoes back a key, we never let it reach the screen.
String sanitizeAiErrorDetails(String raw) {
  if (raw.isEmpty) return raw;
  var s = raw;
  // sk-ant-... / sk-... / bearer tokens
  s = s.replaceAll(
    RegExp(r'sk-[A-Za-z0-9_\-]{10,}'),
    'sk-***',
  );
  s = s.replaceAll(
    RegExp(r'Bearer\s+[A-Za-z0-9_\-\.]{10,}', caseSensitive: false),
    'Bearer ***',
  );
  // x-api-key: xxxx headers
  s = s.replaceAll(
    RegExp(r'(x-api-key["\s:=]+)[^"\s,]{6,}', caseSensitive: false),
    r'$1***',
  );
  // AIza... (Google API keys)
  s = s.replaceAll(RegExp(r'AIza[0-9A-Za-z\-_]{20,}'), 'AIza***');
  // Clamp length — one-liner is enough for support.
  if (s.length > 600) s = '${s.substring(0, 600)}…';
  return s;
}

/// The visual error card (replaces a pending assistant turn on failure).
class AiErrorCard extends StatefulWidget {
  final AiError error;
  final AiErrorLocale locale;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onRetry;
  final void Function(String url)? onOpenExternal;

  const AiErrorCard({
    super.key,
    required this.error,
    required this.locale,
    this.onOpenSettings,
    this.onRetry,
    this.onOpenExternal,
  });

  @override
  State<AiErrorCard> createState() => _AiErrorCardState();
}

class _AiErrorCardState extends State<AiErrorCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final t = ui.AppTheme.of(context);
    final info = describeAiError(widget.error, widget.locale);
    final safeDetails = sanitizeAiErrorDetails(widget.error.message);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceElevated,
        borderRadius: BorderRadius.circular(ui.AppTheme.radiusLg),
        border: Border(
          left: BorderSide(color: t.danger, width: 3),
          top: BorderSide(color: t.border),
          right: BorderSide(color: t.border),
          bottom: BorderSide(color: t.border),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 16, color: t.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  info.headline,
                  style: t.body(
                    color: t.textPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _ctaButton(t, info),
              const SizedBox(width: 8),
              _disclosureButton(t),
            ],
          ),
          if (_expanded && safeDetails.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: t.surfaceSunken,
                borderRadius: BorderRadius.circular(ui.AppTheme.radiusSm),
                border: Border.all(color: t.border),
              ),
              child: SelectableText(
                safeDetails,
                style: t.mono(size: 11, color: t.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _ctaButton(ui.AppTheme t, AiErrorInfo info) {
    return ui.AppButton.primary(
      label: info.actionLabel,
      size: ui.AppButtonSize.sm,
      onPressed: () {
        switch (info.action) {
          case AiErrorAction.openSettings:
            widget.onOpenSettings?.call();
            break;
          case AiErrorAction.retry:
            widget.onRetry?.call();
            break;
          case AiErrorAction.openBilling:
            if (info.billingUrl != null) {
              widget.onOpenExternal?.call(info.billingUrl!);
            }
            break;
        }
      },
    );
  }

  Widget _disclosureButton(ui.AppTheme t) {
    final label =
        widget.locale == AiErrorLocale.zhTW ? '詳細資訊' : 'Details';
    return ui.AppButton.ghost(
      label: _expanded ? label : label,
      size: ui.AppButtonSize.sm,
      icon: _expanded
          ? Icons.keyboard_arrow_up_rounded
          : Icons.keyboard_arrow_down_rounded,
      onPressed: () => setState(() => _expanded = !_expanded),
    );
  }
}
