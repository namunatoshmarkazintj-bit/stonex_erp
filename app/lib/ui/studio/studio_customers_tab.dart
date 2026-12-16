import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/repositories.dart';
import '../../data/studio_repository.dart';
import '../../domain/models.dart';
import '../../domain/studio_models.dart';
import '../common.dart';
import 'studio_widgets.dart';

class StudioCustomersTab extends StatefulWidget {
  const StudioCustomersTab({
    super.key,
    required this.repo,
    required this.canEdit,
    required this.canCreateSale,
  });

  final StudioRepository repo;
  final bool canEdit;
  final bool canCreateSale;

  @override
  State<StudioCustomersTab> createState() => _StudioCustomersTabState();
}

class _StudioCustomersTabState extends State<StudioCustomersTab> {
  List<StudioDesign> _designs = [];
  List<Customer> _customers = [];
  bool _loading = true;
  String _statusFilter = 'Barchasi';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.repo.designs(),
        context.read<AppRepositories>().customers.listCustomers(),
      ]);
      if (mounted) {
        setState(() {
          _designs = res[0] as List<StudioDesign>;
          _customers = res[1] as List<Customer>;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showMessage(context, 'Yuklashda xatolik: $e', error: true);
      }
    }
  }

  Future<void> _editCustomerLink(StudioDesign d) async {
    Customer? pickedCustomer = _customers
        .where((c) => c.id == d.customerId)
        .firstOrNull;
    final nameCtrl = TextEditingController(text: d.customerName ?? '');
    final phoneCtrl = TextEditingController(text: d.customerPhone ?? '');
    final notesCtrl = TextEditingController(text: d.notes ?? '');
    String status = d.orderStatus;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: context.cardColor,
          title: Text('Mijozga biriktirish — ${d.title}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<Customer?>(
                    value: pickedCustomer,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'ERP Mijozlar bazasidan tanlash'),
                    items: [
                      const DropdownMenuItem<Customer?>(
                          value: null, child: Text('Tanlanmagan')),
                      ..._customers.map((c) => DropdownMenuItem<Customer?>(
                            value: c,
                            child: Text('${c.name} (${c.phone ?? ''})'),
                          )),
                    ],
                    onChanged: (c) => setS(() {
                      pickedCustomer = c;
                      if (c != null) {
                        nameCtrl.text = c.name;
                        phoneCtrl.text = c.phone ?? '';
                      }
                    }),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Mijoz ismi'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phoneCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Telefon raqami'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: status,
                    decoration:
                        const InputDecoration(labelText: 'Buyurtma holati'),
                    items: const [
                      DropdownMenuItem(value: 'new', child: Text('Yangi')),
                      DropdownMenuItem(
                          value: 'in_review', child: Text('Ko‘rib chiqilmoqda')),
                      DropdownMenuItem(
                          value: 'ordered', child: Text('Buyurtma berilgan')),
                      DropdownMenuItem(
                          value: 'completed', child: Text('Yakunlangan')),
                    ],
                    onChanged: (v) => setS(() => status = v ?? 'new'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Izohlar'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Bekor')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.neonLime,
                foregroundColor: AppColors.ink,
              ),
              child: const Text('Saqlash'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await widget.repo.updateDesign(
        d.id,
        customerId: pickedCustomer?.id,
        customerName: nameCtrl.text.trim(),
        customerPhone: phoneCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
        orderStatus: status,
      );
      _load();
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _createSaleFromDesign(StudioDesign d) async {
    final paidCtrl = TextEditingController(text: '0');
    String method = 'naqd';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: context.cardColor,
          title: const Text('Dizayndan sotuv / buyurtma yaratish'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Dizayn: ${d.title}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('Mijoz: ${d.customerName ?? 'Noma’lum'}'),
                Text('Jami summa: ${money(d.estimatedTotal)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, color: Color(0xFF10B981))),
                const SizedBox(height: 12),
                TextField(
                  controller: paidCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'Oldindan to‘lov (avans, so‘m)'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: method,
                  decoration: const InputDecoration(labelText: 'To‘lov turi'),
                  items: const [
                    DropdownMenuItem(value: 'naqd', child: Text('Naqd pul')),
                    DropdownMenuItem(value: 'karta', child: Text('Karta')),
                    DropdownMenuItem(value: 'bank', child: Text('Bank')),
                  ],
                  onChanged: (v) => setS(() => method = v ?? 'naqd'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Bekor')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.neonLime,
                foregroundColor: AppColors.ink,
              ),
              child: const Text('Sotuv yaratish'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        final paid = parseInput(paidCtrl.text) ?? 0;
        final updated = await widget.repo
            .createSaleFromDesign(d.id, paid: paid, paymentMethod: method);
        if (mounted) {
          showMessage(
              context, 'Sotuv/Buyurtma #${updated.saleId} yaratildi!');
          _load();
        }
      } catch (e) {
        if (mounted) showMessage(context, 'Xatolik: $e', error: true);
      }
    }
    paidCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _designs.where((d) {
      if (_statusFilter != 'Barchasi' && d.orderStatus != _statusFilter) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderColor),
          ),
          child: Row(
            children: [
              const Text('Buyurtma holati:',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              DropdownButton<String>(
                value: _statusFilter,
                items: const [
                  DropdownMenuItem(value: 'Barchasi', child: Text('Barchasi')),
                  DropdownMenuItem(value: 'new', child: Text('Yangi')),
                  DropdownMenuItem(
                      value: 'in_review', child: Text('Ko‘rib chiqilmoqda')),
                  DropdownMenuItem(
                      value: 'ordered', child: Text('Buyurtma berilgan')),
                  DropdownMenuItem(
                      value: 'completed', child: Text('Yakunlangan')),
                ],
                onChanged: (v) =>
                    setState(() => _statusFilter = v ?? 'Barchasi'),
              ),
              const Spacer(),
              IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (filtered.isEmpty)
          Expanded(
            child: Center(
              child: Text(
                'Mijozlar dizaynlari topilmadi',
                style: TextStyle(color: context.mutedColor),
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, idx) {
                final d = filtered[idx];
                final thumb = ApiClient.resolveUrl(
                  d.resultImageUrl?.isNotEmpty == true
                      ? d.resultImageUrl
                      : d.originalImageUrl,
                );
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.cardColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.borderColor),
                  ),
                  child: Row(
                    children: [
                      InkWell(
                        onTap: () => showStudioImageZoom(context, thumb,
                            title: d.title),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.network(thumb,
                              width: 82, height: 82, fit: BoxFit.cover),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.title,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 14.5),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Mijoz: ${d.customerName ?? 'Biriktirilmagan'} ${d.customerPhone != null ? '• ${d.customerPhone}' : ''}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            Text(
                              'Mahsulotlar: ${d.placements.map((p) => p.productName).join(', ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12, color: context.mutedColor),
                            ),
                            if ((d.notes ?? '').isNotEmpty)
                              Text(
                                'Izoh: ${d.notes}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11.5, color: context.mutedColor),
                              ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            money(d.estimatedTotal),
                            style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                                color: Color(0xFF10B981)),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.canEdit)
                                OutlinedButton.icon(
                                  onPressed: () => _editCustomerLink(d),
                                  icon: const Icon(Icons.person_add_alt_1_rounded,
                                      size: 15),
                                  label: const Text('Mijoz / Holat',
                                      style: TextStyle(fontSize: 12)),
                                ),
                              if (widget.canCreateSale && d.saleId == null) ...[
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: () => _createSaleFromDesign(d),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.neonLime,
                                    foregroundColor: AppColors.ink,
                                  ),
                                  icon: const Icon(Icons.point_of_sale_rounded,
                                      size: 15),
                                  label: const Text('Sotuv yaratish',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800)),
                                ),
                              ] else if (d.saleId != null) ...[
                                const SizedBox(width: 8),
                                Chip(
                                  label: Text('Buyurtma #${d.saleId}',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
