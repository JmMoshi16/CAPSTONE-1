import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/firebase_service.dart';
import '../../models/models.dart';
import '../../core/admin_theme.dart';
import '../../core/crave_menu.dart';
import '../../widgets/ui.dart';



class AdminRewardsScreen extends StatefulWidget {
  final List<Reward> rewards;
  final VoidCallback onChanged;
  const AdminRewardsScreen({super.key, required this.rewards, required this.onChanged, this.saveMenu});

  /// Replaces the Firestore batch write in widget tests; the app always leaves it null.
  @visibleForTesting
  final Future<void> Function(List<Reward> add, Map<String, int> costs)? saveMenu;
  @override
  State<AdminRewardsScreen> createState() => _AdminRewardsScreenState();
}

class _AdminRewardsScreenState extends State<AdminRewardsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Redemption> _redemptions = [];
  bool _loadingRedemptions = true;
  bool _redemptionsError = false;
  String _codeQuery = '';
  final Set<String> _claiming = {};
  /// Rewards deleted but still undoable (hidden until the Undo snackbar closes).
  final Set<String> _hidden = {};
  List<Reward> get _visibleRewards => widget.rewards.where((r) => !_hidden.contains(r.id)).toList();
  bool _addingMenu = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadRedemptions();
  }

  @override
  void dispose() { _tabController.dispose(); super.dispose(); }

  Future<void> _loadRedemptions() async {
    try {
      final r = await FirebaseService.getAllRedemptions().timeout(const Duration(seconds: 15));
      if (mounted) setState(() { _redemptions = r; _loadingRedemptions = false; _redemptionsError = false; });
    } catch (_) {
      if (mounted) setState(() { _loadingRedemptions = false; _redemptionsError = true; });
    }
  }

  void _snack(String msg, {bool error = false}) =>
      AppSnackbar.show(context, msg, kind: error ? SnackKind.error : SnackKind.success);

  void _showForm({Reward? reward}) {
    final titleCtrl = TextEditingController(text: reward?.title ?? '');
    final descCtrl = TextEditingController(text: reward?.description ?? '');
    final pointsCtrl = TextEditingController(text: reward?.pointsCost.toString() ?? '');
    // Blank = unlimited (-1). Audit M-12: stock could not be set from any admin UI.
    final stockCtrl = TextEditingController(
        text: (reward == null || reward.stock == -1) ? '' : reward.stock.toString());
    String category = reward?.category ?? 'Coffee';
    bool isActive = reward?.isActive ?? true;
    final formKey = GlobalKey<FormState>();
    bool saving = false;   // disables Save while writing (a double tap used to add the reward twice)
    final categories = ['Coffee', 'Food', 'Discount', 'Other'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => StatefulBuilder(
        // Scrolls above the keyboard: on a small phone the form is taller than what is left.
        builder: (ctx, setS) => SingleChildScrollView(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom,
              left: 20, right: 20, top: 20),
          child: Form(
            key: formKey,
            // Inline validation: each field shows its message as soon as it has been touched.
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(child: Container(width: 40, height: 4,
                    decoration: BoxDecoration(color: kBorder, borderRadius: BorderRadius.circular(2)))),
                const SizedBox(height: AppSpace.md),
                Text(reward == null ? 'Add new reward' : 'Edit reward',
                    style: const TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.bold, fontSize: AdminSize.heading)),
                const SizedBox(height: AppSpace.md),
                _field(titleCtrl, 'Title', Icons.title_rounded),
                const SizedBox(height: 10),
                _field(descCtrl, 'Description', Icons.description_rounded),
                const SizedBox(height: 10),
                _field(pointsCtrl, 'Points cost', Icons.stars_rounded, keyboardType: TextInputType.number,
                    validator: (v) => (int.tryParse(v!.trim()) ?? 0) > 0 ? null : 'Enter a whole number above 0'),
                const SizedBox(height: 10),
                _field(stockCtrl, 'Stock (leave blank for unlimited)', Icons.inventory_2_rounded,
                    keyboardType: TextInputType.number,
                    validator: (v) => v!.trim().isEmpty || (int.tryParse(v.trim()) ?? -1) >= 0
                        ? null : 'Enter 0 or more, or leave blank'),
                const SizedBox(height: 10),
                // Category dropdown
                DropdownButtonFormField<String>(
                  initialValue: category,
                  dropdownColor: kCard,
                  style: const TextStyle(color: AdminColors.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Category',
                    labelStyle: const TextStyle(color: AdminColors.textSecondary),
                    prefixIcon: const Icon(Icons.category_rounded, color: kGreen, size: 20),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.07),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide.none),
                  ),
                  items: categories.map((c) => DropdownMenuItem(value: c,
                      child: Row(children: [
                        Icon(_catIcon(c), size: 16, color: AdminColors.textSecondary),
                        const SizedBox(width: AppSpace.xs),
                        Text(c),
                      ]))).toList(),
                  onChanged: (v) => setS(() => category = v!),
                ),
                const SizedBox(height: 10),
                // Active toggle
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: AppSpace.xxs),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(AppRadius.md)),
                  child: Row(children: [
                    const Icon(Icons.toggle_on_rounded, color: kGreen, size: 20),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('Active (visible to customers)', style: TextStyle(color: AdminColors.textSecondary, fontSize: AdminSize.body))),
                    Switch(value: isActive, onChanged: (v) => setS(() => isActive = v),
                        activeThumbColor: kGreen, activeTrackColor: kGreen.withValues(alpha: 0.3)),
                  ]),
                ),
                const SizedBox(height: AppSpace.lg),
                SizedBox(
                  width: double.infinity, height: 52,
                  child: ElevatedButton(
                    onPressed: saving ? null : () async {
                      if (!formKey.currentState!.validate()) {
                        AppHaptics.error();
                        return;
                      }
                      setS(() => saving = true);
                      final r = Reward(
                        id: reward?.id,
                        title: titleCtrl.text.trim(),
                        description: descCtrl.text.trim(),
                        pointsCost: int.parse(pointsCtrl.text.trim()),
                        category: category,
                        isActive: isActive,
                        stock: int.tryParse(stockCtrl.text.trim()) ?? -1,
                      );
                      try {
                        if (reward == null) {
                          await FirebaseService.addReward(r);
                        } else {
                          // Only the fields the admin changed: a redemption may have lowered the
                          // stock while this form was open (audit M-12).
                          final changes = r.toMap()
                            ..removeWhere((k, v) => reward.toMap()[k] == v);
                          if (changes.isNotEmpty) await FirebaseService.updateReward(reward.id!, changes);
                        }
                        widget.onChanged();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) _snack(reward == null ? '"${r.title}" added' : 'Changes saved');
                      } catch (_) {
                        if (ctx.mounted) {
                          setS(() => saving = false);
                          AppSnackbar.error(ctx, 'Could not save the reward. Check your connection and try again.');
                        }
                      }
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: kGreen,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)), elevation: 0),
                    child: saving
                        ? const SizedBox(width: 22, height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AdminColors.onAccent))
                        : Text(reward == null ? 'Add reward' : 'Save changes',
                            style: const TextStyle(color: AdminColors.onAccent, fontWeight: FontWeight.bold, fontSize: AdminSize.stat)),
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      // Free the form's text controllers once the sheet has finished animating away.
      Future.delayed(const Duration(milliseconds: 600), () {
        for (final ctrl in [titleCtrl, descCtrl, pointsCtrl, stockCtrl]) {
          ctrl.dispose();
        }
      });
    });
  }

  /// "27 to add, 4 prices to update": what bringing the rewards in line with the Crave menu would change.
  static String _menuChanges(int add, int reprice) => [
        if (add > 0) '$add to add',
        if (reprice > 0) reprice == 1 ? '1 price to update' : '$reprice prices to update',
      ].join(', ');

  /// Adds the Crave menu items that are not rewards yet and sets menu items to their price tier, after staff confirm.
  Future<void> _updateMenu(List<Reward> missing, Map<String, int> costs) async {
    final confirm = await showAppDialog(context,
        title: 'Update the Crave menu?',
        message: '${_menuChanges(missing.length, costs.length)}. Points follow the menu price: 100 to 160 pts, '
            'from ₱60 and under to ₱130 and up. New items have no stock limit. Rewards that are not on the menu '
            'stay as they are.',
        confirmLabel: 'Update menu');
    if (confirm != true || !mounted) return;
    setState(() => _addingMenu = true);
    try {
      await (widget.saveMenu ?? FirebaseService.saveMenu)(missing, costs);
      widget.onChanged();
      if (mounted) _snack('Crave menu updated');
    } catch (_) {
      if (mounted) _snack("Couldn't update the menu. Check your connection and try again.", error: true);
    } finally {
      if (mounted) setState(() => _addingMenu = false);
    }
  }

  /// Shown while the rewards differ from the Crave menu (items missing, or not at their price tier); gone after.
  Widget _menuOffer(List<Reward> missing, Map<String, int> costs) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, AppSpace.sm, AppSpace.sm, AppSpace.sm),
        decoration: BoxDecoration(
          color: kGreen.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: kGreen.withValues(alpha: 0.3)),
        ),
        child: Row(children: [
          const Icon(Icons.restaurant_menu_rounded, color: kGreen, size: 22),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Crave menu',
                  style: TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.w600, fontSize: AdminSize.title)),
              const SizedBox(height: 2),
              Text(_menuChanges(missing.length, costs.length),
                  style: const TextStyle(color: AdminColors.textSecondary, fontSize: AdminSize.caption)),
            ]),
          ),
          const SizedBox(width: AppSpace.sm),
          _addingMenu
              ? const Padding(
                  padding: EdgeInsets.all(AppSpace.sm),
                  child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: kGreen)),
                )
              : ElevatedButton(
                  onPressed: () => _updateMenu(missing, costs),
                  style: ElevatedButton.styleFrom(backgroundColor: kGreen, elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md))),
                  child: const Text('Update',
                      style: TextStyle(color: AdminColors.onAccent, fontWeight: FontWeight.bold, fontSize: AdminSize.body)),
                ),
        ]),
      );

  /// Staff confirm with the code in front of them before a reward is handed over.
  Future<void> _markClaimed(Redemption r) async {
    final expired = DateTime.now().isAfter(r.expiresAt);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hand over this reward?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(r.rewardTitle, style: const TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.bold, fontSize: AdminSize.stat)),
          if (r.userEmail.isNotEmpty)
            Text(r.userEmail, style: const TextStyle(color: AdminColors.textSecondary, fontSize: AdminSize.body)),
          const SizedBox(height: AppSpace.md),
          const Text("Check this matches the code on the customer's phone:",
              style: TextStyle(color: AdminColors.textSecondary, fontSize: AdminSize.body)),
          const SizedBox(height: AppSpace.xs),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
            decoration: BoxDecoration(color: kDark, borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: AdminColors.border)),
            alignment: Alignment.center,
            child: RedemptionCode(r.redemptionCode,
                style: const TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.w800, fontSize: AdminSize.display,
                    letterSpacing: 3)),
          ),
          if (expired) ...[
            const SizedBox(height: AppSpace.sm),
            Container(
              padding: const EdgeInsets.all(AppSpace.sm),
              decoration: BoxDecoration(color: AdminColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: AdminColors.danger.withValues(alpha: 0.5))),
              child: Row(children: [
                const Icon(Icons.timer_off_rounded, color: AdminColors.danger, size: 18),
                const SizedBox(width: AppSpace.xs),
                Expanded(child: Text('This code expired on ${_formatDate(r.expiresAt)}.',
                    style: const TextStyle(color: AdminColors.danger, fontWeight: FontWeight.w600, fontSize: AdminSize.body))),
              ]),
            ),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel', style: TextStyle(color: AdminColors.textSecondary))),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark as Claimed')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _claiming.add(r.id!));
    try {
      await FirebaseService.claimRedemption(r.id!);
      await _loadRedemptions();
      if (mounted) _snack('"${r.rewardTitle}" marked as claimed');
    } catch (_) {
      if (mounted) _snack("Couldn't mark it as claimed. Check your connection and try again.", error: true);
    } finally {
      if (mounted) setState(() => _claiming.remove(r.id));
    }
  }

  /// "ABCD EFGH" for reading aloud; matching ignores spaces and case.

  bool _matches(Redemption r) {
    final q = _codeQuery.replaceAll(' ', '').toUpperCase();
    if (q.isEmpty) return true;
    return r.redemptionCode.toUpperCase().contains(q) ||
        r.userEmail.toUpperCase().contains(q) ||
        r.rewardTitle.toUpperCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _redemptions.where((r) => r.status == 'pending').length;

    return Scaffold(
      backgroundColor: kDark,
      body: NestedScrollView(
        headerSliverBuilder: (_, __) => [
          SliverAppBar(
            pinned: true,
            backgroundColor: kCard,
            automaticallyImplyLeading: false,
            title: const Text('Rewards manager', style: TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.bold)),
            actions: [
              IconButton(
                tooltip: 'Add reward',
                icon: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(color: kGreen.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(color: kGreen.withValues(alpha: 0.3))),
                  child: const Icon(Icons.add_rounded, color: kGreen, size: 20),
                ),
                onPressed: _showForm,
              ),
              const SizedBox(width: AppSpace.xs),
            ],
            bottom: TabBar(
              controller: _tabController,
              indicatorColor: kGreen,
              indicatorWeight: 3,
              labelColor: kGreen,
              unselectedLabelColor: AdminColors.textTertiary,
              labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: AdminSize.body),
              tabs: [
                Tab(text: 'Rewards (${widget.rewards.length})'),
                Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Redemptions'),
                  if (pending > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: AdminColors.orange, borderRadius: BorderRadius.circular(AppRadius.md)),
                      child: Text('$pending', style: const TextStyle(color: AdminColors.textPrimary, fontSize: AdminSize.caption, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ]))),
              ],
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabController,
          children: [_buildRewards(), _buildRedemptions()],
        ),
      ),
    );
  }

  Widget _buildRewards() {
    final missing = craveMenuToAdd(widget.rewards);
    final costs = craveMenuRepricing(widget.rewards);
    final offer = missing.isNotEmpty || costs.isNotEmpty;
    // Also when every reward is waiting on Undo. Scrollable, so it can be refreshed and never
    // overflows when the keyboard (the add form) shrinks the page.
    if (_visibleRewards.isEmpty) {
      return EcoRefresh(
        onRefresh: () async => widget.onChanged(),
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
          if (offer)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.md, 0),
              sliver: SliverToBoxAdapter(child: _menuOffer(missing, costs)),
            ),
          SliverFillRemaining(hasScrollBody: false, child: EmptyState(
            icon: Icons.card_giftcard_rounded,
            title: 'No rewards yet',
            message: 'Add the first reward customers can redeem.',
            actionLabel: 'Add first reward',
            onAction: _showForm,
          )),
        ]),
      );
    }

    return EcoRefresh(
      onRefresh: () async => widget.onChanged(),
      child: ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.md, 110),
      itemCount: _visibleRewards.length + (offer ? 1 : 0),
      itemBuilder: (_, i) {
        if (offer) {
          if (i == 0) return _menuOffer(missing, costs);
          i--;
        }
        final r = _visibleRewards[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: kCard,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: r.isActive ? kGreen.withValues(alpha: 0.2) : kBorder),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: AppSpace.xs),
            leading: rewardPhoto(r.title, r.photo) != null
                ? RewardArt(title: r.title, category: r.category, size: 48, muted: !r.isActive, photo: r.photo)
                : Container(
              width: 48, height: 48,
              decoration: BoxDecoration(
                color: r.isActive ? kGreen.withValues(alpha: 0.1) : Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: r.isActive ? kGreen.withValues(alpha: 0.3) : kBorder),
              ),
              child: Icon(_catIcon(r.category), color: r.isActive ? kGreen : AdminColors.textTertiary, size: 22),
            ),
            title: Row(children: [
              Expanded(child: Text(r.title, style: TextStyle(color: r.isActive ? AdminColors.textPrimary : AdminColors.textTertiary,
                  fontWeight: FontWeight.w600, fontSize: AdminSize.title))),
              if (!r.isActive)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: AdminColors.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.sm)),
                  child: const Text('Inactive', style: TextStyle(color: AdminColors.danger, fontSize: AdminSize.caption, fontWeight: FontWeight.bold)),
                ),
            ]),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 2),
              Text(r.description, style: const TextStyle(color: AdminColors.textTertiary, fontSize: AdminSize.caption),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: AppSpace.xxs),
              Wrap(spacing: AppSpace.xs, runSpacing: AppSpace.xxs, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.stars_rounded, color: AdminColors.gold, size: 12),
                  const SizedBox(width: 3),
                  Flexible(child: Text('${formatCount(r.pointsCost)} pts', overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AdminColors.gold, fontSize: AdminSize.caption, fontWeight: FontWeight.w600))),
                ]),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(AppRadius.sm)),
                  child: Text(r.category, style: const TextStyle(color: AdminColors.textTertiary, fontSize: AdminSize.caption)),
                ),
              ]),
            ]),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Tap(
                label: 'Edit ${r.title}',
                tooltip: true,
                onTap: () => _showForm(reward: r),
                child: Container(padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(color: AdminColors.blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AdminColors.blue.withValues(alpha: 0.2))),
                    child: const Icon(Icons.edit_outlined, color: AdminColors.blue, size: 16)),
              ),
              const SizedBox(width: 6),
              Tap(
                label: 'Delete ${r.title}',
                tooltip: true,
                onTap: () async {
                  final confirm = await showAppDialog(context,
                      title: 'Delete "${r.title}"?',
                      message: 'Customers will no longer see it. You can undo for a few seconds.',
                      confirmLabel: 'Delete',
                      destructive: true);
                  if (confirm != true || !mounted) return;
                  // Hide it at once and offer Undo; the delete runs only when the snackbar closes.
                  AppHaptics.primary();
                  setState(() => _hidden.add(r.id!));
                  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
                  final reason = await messenger.showSnackBar(SnackBar(
                    content: Text('"${r.title}" deleted', style: const TextStyle(color: AdminColors.textPrimary)),
                    backgroundColor: AdminColors.cardAlt,
                    duration: const Duration(seconds: 5),
                    action: SnackBarAction(label: 'Undo', textColor: AdminColors.accent, onPressed: () {}),
                  )).closed;
                  if (reason == SnackBarClosedReason.action) {
                    if (mounted) setState(() => _hidden.remove(r.id));
                    return;
                  }
                  try {
                    await FirebaseService.deleteReward(r.id!);
                    widget.onChanged();
                  } catch (_) {
                    if (mounted) {
                      setState(() => _hidden.remove(r.id));
                      _snack("Couldn't delete the reward. Check your connection and try again.", error: true);
                    }
                  }
                },
                child: Container(padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(color: AdminColors.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AdminColors.danger.withValues(alpha: 0.2))),
                    child: const Icon(Icons.delete_outline_rounded, color: AdminColors.danger, size: 16)),
              ),
            ]),
          ),
        );
      },
    ));
  }

  Widget _buildRedemptions() {
    if (_loadingRedemptions) return const SkeletonList(count: 5);
    if (_redemptionsError) {
      return ErrorState(
        title: "Couldn't load redemptions",
        message: 'Check your connection, then try again.',
        onRetry: () {
          setState(() { _loadingRedemptions = true; _redemptionsError = false; });
          _loadRedemptions();
        },
      );
    }
    if (_redemptions.isEmpty) {
      return EcoRefresh(
        onRefresh: _loadRedemptions,
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
          SliverFillRemaining(hasScrollBody: false, child: EmptyState(
            icon: Icons.receipt_long_rounded,
            title: 'No redemptions yet',
            message: 'Codes appear here when customers redeem a reward.',
            actionLabel: 'Refresh',
            onAction: _loadRedemptions,
          )),
        ]),
      );
    }

    final now = DateTime.now();
    final shown = _redemptions.where(_matches).toList();
    final pending = shown.where((r) => r.status == 'pending' && !now.isAfter(r.expiresAt)).toList();
    final expired = shown.where((r) => r.status == 'pending' && now.isAfter(r.expiresAt)).toList();
    final claimed = shown.where((r) => r.status == 'claimed').toList();

    return EcoRefresh(
      onRefresh: _loadRedemptions,
      child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.md, 110),
      children: [
        // Staff type the code the customer shows (spaces and case ignored).
        TextField(
          onChanged: (v) => setState(() => _codeQuery = v),
          textCapitalization: TextCapitalization.characters,
          style: AppType.code.copyWith(color: AdminColors.textPrimary),
          decoration: InputDecoration(
            hintText: 'Find a code, email or reward',
            hintStyle: const TextStyle(color: AdminColors.textTertiary, letterSpacing: 0, fontWeight: FontWeight.w400),
            prefixIcon: const Icon(Icons.search_rounded, color: AdminColors.textTertiary),
            filled: true,
            fillColor: kDark,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md),
                borderSide: const BorderSide(color: AdminColors.border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md),
                borderSide: const BorderSide(color: AdminColors.border)),
          ),
        ),
        const SizedBox(height: AppSpace.md),
        if (shown.isEmpty)
          EmptyState(icon: Icons.search_off_rounded, title: 'No match for "$_codeQuery"',
              message: 'Check the code on the customer\'s phone.', dense: true),
        if (pending.isNotEmpty) ...[
          _sectionHeader('Waiting for pickup', AdminColors.orange, pending.length),
          const SizedBox(height: AppSpace.sm - 2),
          ...pending.map((r) => _redemptionCard(r, isPending: true)),
          const SizedBox(height: AppSpace.lg),
        ],
        if (expired.isNotEmpty) ...[
          _sectionHeader('Expired, not picked up', AdminColors.danger, expired.length),
          const SizedBox(height: AppSpace.sm - 2),
          ...expired.map((r) => _redemptionCard(r, isPending: true, isExpired: true)),
          const SizedBox(height: AppSpace.lg),
        ],
        if (claimed.isNotEmpty) ...[
          _sectionHeader('Claimed', kGreen, claimed.length),
          const SizedBox(height: AppSpace.sm - 2),
          ...claimed.map((r) => _redemptionCard(r, isPending: false)),
        ],
      ],
    ));
  }

  Widget _sectionHeader(String title, Color color, int count) => Row(children: [
        Container(width: 4, height: 16, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: AppSpace.xs),
        Text(title, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: AdminSize.title)),
        const SizedBox(width: AppSpace.xs),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs, vertical: 2),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Text('$count', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: AdminSize.caption)),
        ),
      ]);

  Widget _redemptionCard(Redemption r, {required bool isPending, bool isExpired = false}) {
    final accent = isExpired ? AdminColors.danger : (isPending ? AdminColors.orange : kGreen);
    final busy = _claiming.contains(r.id);
    return _copyOnLongPress(r, Container(
      margin: const EdgeInsets.only(bottom: AppSpace.sm - 2),
      padding: const EdgeInsets.all(AppSpace.md - 2),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: isPending ? accent.withValues(alpha: 0.45) : kBorder, width: isExpired ? 1.5 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.md)),
            child: Icon(isExpired ? Icons.timer_off_rounded : (isPending ? Icons.hourglass_top_rounded : Icons.check_circle_rounded),
                color: accent, size: 22),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.rewardTitle, style: const TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.bold, fontSize: AdminSize.title)),
            Text(r.userEmail.isNotEmpty ? r.userEmail : r.userId.substring(0, r.userId.length.clamp(0, 8)),
                style: const TextStyle(color: AdminColors.textTertiary, fontSize: AdminSize.label)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('-${r.pointsUsed} pts', style: const TextStyle(color: AdminColors.danger, fontWeight: FontWeight.bold, fontSize: AdminSize.body)),
            if (isExpired)
              Container(
                margin: const EdgeInsets.only(top: AppSpace.xxs),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs, vertical: 2),
                decoration: BoxDecoration(color: AdminColors.danger.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: const Text('EXPIRED', style: TextStyle(color: AdminColors.danger, fontWeight: FontWeight.w800, fontSize: AdminSize.caption, letterSpacing: 1)),
              ),
          ]),
        ]),
        const SizedBox(height: AppSpace.sm - 2),
        // Redemption code
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
          decoration: BoxDecoration(color: kDark, borderRadius: BorderRadius.circular(AppRadius.sm + 2), border: Border.all(color: kBorder)),
          child: Row(children: [
            const Icon(Icons.confirmation_number_rounded, color: AdminColors.textTertiary, size: 16),
            const SizedBox(width: AppSpace.xs),
            Expanded(
              child: RedemptionCode(r.redemptionCode,
                  style: TextStyle(color: AdminColors.textPrimary, fontWeight: FontWeight.w800, fontSize: AdminSize.heading,
                      decoration: isExpired ? TextDecoration.lineThrough : null,
                      decorationColor: AdminColors.danger)),
            ),
            Text(isPending ? (isExpired ? 'Expired ${_formatDate(r.expiresAt)}' : 'Until ${_formatDate(r.expiresAt)}')
                    : _formatDate(r.redeemedAt),
                style: TextStyle(color: isExpired ? AdminColors.danger : AdminColors.textTertiary, fontSize: AdminSize.caption)),
          ]),
        ),
        if (isPending) ...[
          const SizedBox(height: AppSpace.sm - 2),
          SizedBox(
            width: double.infinity, height: 48,
            child: isExpired
                ? OutlinedButton.icon(
                    onPressed: busy ? null : () => _markClaimed(r),
                    style: OutlinedButton.styleFrom(foregroundColor: AdminColors.danger,
                        side: BorderSide(color: AdminColors.danger.withValues(alpha: 0.6)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm + 2))),
                    icon: const Icon(Icons.warning_amber_rounded, size: 18),
                    label: const Text('Review expired code', style: TextStyle(fontWeight: FontWeight.bold, fontSize: AdminSize.body)),
                  )
                : ElevatedButton.icon(
                    onPressed: busy ? null : () => _markClaimed(r),
                    style: ElevatedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm + 2))),
                    icon: busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AdminColors.onAccent))
                        : const Icon(Icons.check_rounded, size: 18),
                    label: Text(busy ? 'Saving…' : 'Mark as Claimed', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: AdminSize.body)),
                  ),
          ),
        ],
      ]),
    ));
  }

  /// Long-press a redemption to copy its code (handy when typing it elsewhere).
  Widget _copyOnLongPress(Redemption r, Widget child) => Semantics(
        onLongPressHint: 'copy the code',
        onLongPress: () => _copyCode(r),
        child: GestureDetector(onLongPress: () => _copyCode(r), child: child),
      );

  void _copyCode(Redemption r) {
    AppHaptics.primary();
    Clipboard.setData(ClipboardData(text: r.redemptionCode));
    AppSnackbar.success(context, 'Code ${r.redemptionCode} copied');
  }

  String _formatDate(DateTime dt) => AppDates.day(dt);

  IconData _catIcon(String cat) {
    switch (cat) {
      case 'Coffee': return Icons.coffee_rounded;
      case 'Food': return Icons.fastfood_rounded;
      case 'Discount': return Icons.local_offer_rounded;
      default: return Icons.card_giftcard_rounded;
    }
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon,
          {TextInputType keyboardType = TextInputType.text, FormFieldValidator<String>? validator}) =>
      TextFormField(
        controller: ctrl,
        keyboardType: keyboardType,
        style: const TextStyle(color: AdminColors.textPrimary),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: AdminColors.textSecondary),
          prefixIcon: Icon(icon, color: kGreen, size: 20),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.07),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide.none),
        ),
        validator: validator ?? (v) => v!.trim().isEmpty ? 'Required' : null,
      );
}
