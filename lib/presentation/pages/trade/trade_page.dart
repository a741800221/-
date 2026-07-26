import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../bloc/trade/trade_bloc.dart';
import '../../bloc/trade/trade_event.dart';
import '../../bloc/trade/trade_state.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../core/theme/app_theme.dart';
import '../../widgets/state_views.dart';

class TradePage extends StatefulWidget {
  final String? fundCode;
  const TradePage({super.key, this.fundCode});

  @override
  State<TradePage> createState() => _TradePageState();
}

class _TradePageState extends State<TradePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    final bloc = context.read<TradeBloc>();
    bloc.add(TradeLoadRecords(fundCode: widget.fundCode));
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(

      appBar: _buildAppBar(),
      body: _buildBody(),
      floatingActionButton: _buildFAB(context),
    );
  }

  AppBar _buildAppBar() {
    return AppBar(

      elevation: 0,
      title: Text('交易记录', style: TextStyle(color: AppTheme.textPrimaryOf(context))),
      iconTheme: IconThemeData(color: AppTheme.textPrimaryOf(context)),
      bottom: TabBar(
        controller: _tabController,
        labelColor: AppTheme.brandOf(context),
        unselectedLabelColor: AppTheme.textSecondaryOf(context),
        indicatorColor: AppTheme.brandOf(context),
        tabs: const [
          Tab(text: '全部'),
          Tab(text: '买入'),
          Tab(text: '卖出'),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return BlocConsumer<TradeBloc, TradeState>(
      listener: (ctx, state) {
        if (state.status == TradeBlocStatus.saved) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(
              content: Text('交易记录已保存'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      builder: (ctx, state) {
        if (state.status == TradeBlocStatus.loading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (state.status == TradeBlocStatus.error) {
          return _buildError(state.errorMessage ?? '加载失败');
        }

        final filtered = switch (_tabController.index) {
          1 => state.records.where((r) => r.type == TradeType.buy).toList(),
          2 => state.records.where((r) => r.type == TradeType.sell).toList(),
          _ => state.records,
        };

        if (filtered.isEmpty) {
          return _buildEmpty();
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: filtered.length,
          itemBuilder: (ctx2, i) => _buildRecordCard(ctx2, filtered[i]),
        );
      },
    );
  }

  Widget _buildFAB(BuildContext context) {
    return FloatingActionButton.extended(
      onPressed: () => _showAddDialog(context),
      backgroundColor: AppTheme.brandOf(context),
      icon: const Icon(Icons.add, color: AppTheme.textInverse),
      label: const Text('新增交易', style: TextStyle(color: AppTheme.textInverse)),
    );
  }

  Widget _buildError(String msg) {
    return ErrorStateView(
      message: msg,
      onRetry: () => context
          .read<TradeBloc>()
          .add(TradeLoadRecords(fundCode: widget.fundCode)),
    );
  }

  Widget _buildEmpty() {
    return const EmptyStateView(
      icon: Icons.receipt_long,
      title: '暂无交易记录',
      subtitle: '点击右下角添加买入/卖出记录',
    );
  }

  Widget _buildRecordCard(BuildContext ctx, TradeRecord record) {
    final typeLabel = switch (record.type) {
      TradeType.buy => '买入',
      TradeType.sell => '卖出',
      TradeType.dividend => '分红',
      TradeType.autoInvest => '定投',
    };
    final typeColor = switch (record.type) {
      TradeType.buy => AppTheme.statusSuccess,
      TradeType.sell => AppTheme.statusError,
      _ => AppTheme.brandOf(context),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.borderOf(context), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.surfacePage(context),
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                ),
                child: Text(typeLabel,
                    style: TextStyle(
                        fontSize: 12,
                        color: typeColor,
                        fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(record.name,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimaryOf(context))),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline,
                    size: 20, color: AppTheme.textSecondaryOf(context)),
                onPressed: () => _confirmDelete(ctx, record),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _infoChip('代码', record.code),
              const SizedBox(width: 16),
              _infoChip('日期', record.date),
              const SizedBox(width: 16),
              _infoChip('金额', '¥${record.amount.toStringAsFixed(0)}'),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _infoChip(
                  '净值',
                  record.netValue > 0
                      ? record.netValue.toStringAsFixed(4)
                      : '--'),
              const SizedBox(width: 16),
              _infoChip(
                  '份额',
                  record.shares.abs() > 0
                      ? record.shares.abs().toStringAsFixed(2)
                      : '--'),
              const SizedBox(width: 16),
              _infoChip('手续费',
                  record.fee > 0 ? '¥${record.fee.toStringAsFixed(2)}' : '--'),
            ],
          ),
          if (record.remark != null && record.remark!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(record.remark!,
                style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondaryOf(context).withValues(alpha: 0.7))),
          ],
        ],
      ),
    );
  }

  Widget _infoChip(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondaryOf(context).withValues(alpha: 0.6))),
        Text(value,
            style: TextStyle(
                fontSize: 13,
                color: AppTheme.textPrimaryOf(context),
                fontWeight: FontWeight.w500,
                fontFeatures: AppTheme.tabularFigures)),
      ],
    );
  }

  void _confirmDelete(BuildContext ctx, TradeRecord record) {
    showDialog(
      context: ctx,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceCard(context),
        title:
            Text('删除确认', style: TextStyle(color: AppTheme.textPrimaryOf(context))),
        content: Text('确定删除 "${record.name}" 的交易记录？',
            style: TextStyle(color: AppTheme.textSecondaryOf(context))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dlgCtx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              Navigator.pop(dlgCtx);
              context.read<TradeBloc>().add(TradeDelete(record.id));
            },
            child: const Text('删除', style: TextStyle(color: AppTheme.statusError)),
          ),
        ],
      ),
    );
  }

  void _showAddDialog(BuildContext ctx) {
    showModalBottomSheet(
      context: ctx,

      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.radiusSheet)),
      ),
      builder: (sheetCtx) => _AddTradeSheet(fundCode: widget.fundCode),
    );
  }
}

// ── 新增交易表单 ───────────────────────────────────────────

class _AddTradeSheet extends StatefulWidget {
  final String? fundCode;
  const _AddTradeSheet({this.fundCode});

  @override
  State<_AddTradeSheet> createState() => _AddTradeSheetState();
}

class _AddTradeSheetState extends State<_AddTradeSheet> {
  final _codeCtrl = TextEditingController(text: '');
  final _nameCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _navCtrl = TextEditingController();
  final _feeCtrl = TextEditingController(text: '0');
  final _remarkCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  TradeType _type = TradeType.buy;
  String _date = DateTime.now().toIso8601String().split('T')[0];

  @override
  void initState() {
    super.initState();
    if (widget.fundCode != null) {
      _codeCtrl.text = widget.fundCode!;
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _amountCtrl.dispose();
    _navCtrl.dispose();
    _feeCtrl.dispose();
    _remarkCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext ctx) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(ctx).viewInsets.bottom,
        left: 20,
        right: 20,
        top: 20,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 拖动条
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: AppTheme.textSecondaryOf(context).withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 20),
              Text('新增交易',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimaryOf(context))),
              const SizedBox(height: 20),

              // 交易类型
              NeutralSegmented(
                labels: const ['买入', '卖出', '定投'],
                selectedIndex: switch (_type) {
                  TradeType.sell => 1,
                  TradeType.autoInvest => 2,
                  _ => 0,
                },
                onChanged: (i) => setState(() {
                  _type = switch (i) {
                    1 => TradeType.sell,
                    2 => TradeType.autoInvest,
                    _ => TradeType.buy,
                  };
                }),
              ),
              const SizedBox(height: 16),

              // 基金代码
              TextFormField(
                controller: _codeCtrl,
                style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                decoration: _inputDeco('基金代码 *', hint: '如 005827'),
                keyboardType: TextInputType.text,
                validator: (v) => v == null || v.isEmpty ? '请输入基金代码' : null,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),

              // 基金名称
              TextFormField(
                controller: _nameCtrl,
                style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                decoration: _inputDeco('基金名称 *', hint: '如 易方达蓝筹精选混合'),
                validator: (v) => v == null || v.isEmpty ? '请输入基金名称' : null,
              ),
              const SizedBox(height: 12),

              // 金额 + 净值
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _amountCtrl,
                      style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                      decoration: _inputDeco('金额(元) *', hint: '1000'),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) => v == null || v.isEmpty ? '必填' : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _navCtrl,
                      style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                      decoration: _inputDeco('净值', hint: '2.1540'),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 日期
              _dateField(),
              const SizedBox(height: 12),

              // 手续费
              TextFormField(
                controller: _feeCtrl,
                style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                decoration: _inputDeco('手续费(元)', hint: '0'),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 12),

              // 备注
              TextFormField(
                controller: _remarkCtrl,
                style: TextStyle(color: AppTheme.textPrimaryOf(context)),
                decoration: _inputDeco('备注', hint: '可选'),
              ),
              const SizedBox(height: 24),

              // 提交
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandOf(context),
                    foregroundColor: AppTheme.textInverse,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusMd)),
                  ),
                  child: const Text('保存',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dateField() {
    return GestureDetector(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: DateTime.now(),
          firstDate: DateTime(2020),
          lastDate: DateTime.now(),
        );
        if (picked != null) {
          setState(() => _date = picked.toIso8601String().split('T')[0]);
        }
      },
      child: InputDecorator(
        decoration: _inputDeco('交易日期'),
        child: Row(
          children: [
            Text(_date,
                style:
                    TextStyle(color: AppTheme.textPrimaryOf(context), fontSize: 15)),
            const Spacer(),
            Icon(Icons.calendar_today,
                size: 18, color: AppTheme.textSecondaryOf(context)),
          ],
        ),
      ),
    );
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    final amount = double.tryParse(_amountCtrl.text) ?? 0;
    final netValue = double.tryParse(_navCtrl.text) ?? 0;
    final fee = double.tryParse(_feeCtrl.text) ?? 0;

    // 计算份额
    double shares = 0;
    if (netValue > 0 && amount > 0) {
      shares = _type == TradeType.buy
          ? amount / netValue
          : -amount / netValue; // 卖出时 shares 为负表示减少
    }

    final record = TradeRecord(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      code: _codeCtrl.text.trim(),
      name: _nameCtrl.text.trim(),
      type: _type,
      date: _date,
      amount: amount,
      netValue: netValue,
      shares: shares,
      fee: fee,
      remark:
          _remarkCtrl.text.trim().isNotEmpty ? _remarkCtrl.text.trim() : null,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      status: TradeStatus.completed,
    );

    context.read<TradeBloc>().add(TradeAdd(record));
    Navigator.pop(context);
  }

  InputDecoration _inputDeco(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle:
          TextStyle(color: AppTheme.textSecondaryOf(context).withValues(alpha: 0.8)),
      hintStyle:
          TextStyle(color: AppTheme.textSecondaryOf(context).withValues(alpha: 0.4)),
      filled: true,
      fillColor: AppTheme.surfaceCard(context),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMd), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
  }
}
