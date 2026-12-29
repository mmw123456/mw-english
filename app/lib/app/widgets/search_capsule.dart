import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/liquid_glass.dart';

/// 查词搜索框（词库页与查词页共用）。
class SearchCapsule extends StatelessWidget {
  const SearchCapsule({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    this.onSubmitted,
    this.hint = '查词，中英均可',
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<String>? onSubmitted;
  final String hint;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return GlassSurface(
      radius: 999,
      blur: 0,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(Icons.search, size: 18, color: p.textTertiary),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: onSubmitted != null
                  ? TextInputAction.search
                  : TextInputAction.done,
              autofocus: autofocus,
              cursorColor: p.textPrimary,
              style: text.bodyMedium?.copyWith(color: p.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: text.bodyMedium?.copyWith(
                  color: p.textTertiary,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              if (value.text.isEmpty) return const SizedBox.shrink();
              return GestureDetector(
                onTap: onClear,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(Icons.close, size: 17, color: p.textTertiary),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 空态 / 未查到。
class LookupEmptyState extends StatelessWidget {
  const LookupEmptyState({
    required this.icon,
    required this.title,
    this.note,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final p = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: p.textTertiary),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: text.titleSmall?.copyWith(color: p.textSecondary),
            ),
            if (note != null) ...[
              const SizedBox(height: 8),
              Text(
                note!,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: p.textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
