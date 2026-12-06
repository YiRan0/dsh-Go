// A failed send may restore the editor only while it still belongs to the
// same connection and conversation. Drafts are not moved between targets.
// 引用追问: the passage waiting above the composer goes in front of the text as
// a Markdown blockquote, exactly as it does in the chat.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/bots_state.dart';
import '../../state/composer_quote.dart';

Future<void> sendBotDraft(
  BuildContext context,
  WidgetRef ref,
  TextEditingController input, {
  String? botId,
  String? roomId,
  required Future<bool> Function(String text) send,
}) async {
  final typed = input.text.trim();
  if (typed.isEmpty) return;
  // The passage and its key belong to a target on one host: a Bot's part
  // changes when it gets a new session, and that must not lose the passage.
  // The container outlives this page, so what the reply changes below is not
  // read through the widget's ref: a send that comes back after the person
  // left the chat still lands where it belongs instead of throwing.
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final id = botId ?? roomId;
  final origin = container.read(dsBotProvider);
  final quoteKey = id == null ? null : botQuoteKey(origin.host, id);
  final quotes = container.read(composerQuoteProvider.notifier);
  final quote = quoteKey == null ? null : container.read(composerQuoteProvider)[quoteKey];
  // What the passage looked like as it left. The reply may only undo the state
  // it left behind: a person who removed or replaced the passage meanwhile keeps
  // their choice, even when the new one reads the same as the old.
  final quoteVersion = quoteKey == null ? 0 : quotes.versionOf(quoteKey);
  final text = quote == null ? typed : withQuote(quote, typed);
  final api = container.read(dsBotProvider.notifier).api;
  final part = botId == null ? null : origin.team?.bot(botId)?.sessionId;
  bool sameTarget(DsBotStatus status) =>
      api != null &&
      container.read(dsBotProvider.notifier).api == api &&
      status.host == origin.host &&
      status.hello?.boot == origin.hello?.boot &&
      (botId == null || (status.team?.bot(botId) != null && status.team?.bot(botId)?.sessionId == part)) &&
      (roomId == null || status.team?.room(roomId) != null);
  var retired = false;
  // Retirement is permanent even if the same part or entity reappears before
  // the pending request completes, including changes between rendered frames.
  final subscription = container.listen<DsBotStatus>(dsBotProvider, (_, status) {
    if (!sameTarget(status)) retired = true;
  });
  input.clear();
  try {
    final ok = await send(text);
    // A passage edited after the send left is the person's, not this reply's:
    // only an untouched one may be cleared or brought back.
    final untouched = quoteKey != null && quotes.versionOf(quoteKey) == quoteVersion;
    if (ok) {
      // It went out with the message.
      if (untouched) quotes.clear(quoteKey);
      return;
    }
    // The words never left; what they carry comes back only into a composer
    // that is still on this conversation.
    if (!context.mounted || retired || !sameTarget(container.read(dsBotProvider))) return;
    if (untouched && quote != null && container.read(composerQuoteProvider)[quoteKey] == null) {
      quotes.set(quoteKey, quote);
    }
    if (input.text.isEmpty) input.text = typed;
  } finally {
    subscription.close();
  }
}
