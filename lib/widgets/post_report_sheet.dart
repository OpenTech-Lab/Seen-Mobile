import 'dart:async';

import 'package:flutter/material.dart';

import 'package:mobile/features/metadata/metadata_service.dart';
import 'package:mobile/l10n/app_localizations.dart';
import 'package:mobile/models/media_post.dart';
import 'package:mobile/models/wallet_model.dart';
import 'package:mobile/services/follow_service.dart';
import 'package:mobile/theme/spot_theme.dart';
import 'package:mobile/widgets/user_report_sheet.dart';

typedef PostReportSender =
    Future<void> Function(String reason, String? details);

/// Asks why [post] is being reported and sends the report. Once the server has
/// accepted it, the post stays hidden on this device.
///
/// A failed send is shown in the sheet, which stays open for another try.
Future<void> showPostReportSheet(
  BuildContext context, {
  required MediaPost post,
  required WalletModel wallet,
  PostReportSender? sendReport,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: SpotColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(SpotRadius.lg)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: UserReportSheet(
        title: l10n.reportPostTitle,
        subtitle: l10n.reportPostSubtitle,
        onSubmit: (reason, details) async {
          await (sendReport?.call(reason.storageValue, details) ??
              MetadataService.instance.reportContent(
                postId: post.nostrEventId,
                contentHash: post.contentHash,
                reason: reason.storageValue,
                details: details,
                wallet: wallet,
              ));
          // Here, not after the sheet closes: the person may dismiss the sheet
          // while the report is still being sent.
          unawaited(FollowService.instance.hidePost(post.nostrEventId));
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.reportedContentHidden)),
          );
        },
      ),
    ),
  );
}
