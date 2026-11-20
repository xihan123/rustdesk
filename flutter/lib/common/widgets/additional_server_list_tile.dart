import 'package:flutter/material.dart';

/// A server row that keeps the address readable when dialog actions are wide.
class AdditionalServerListTile extends StatelessWidget {
  const AdditionalServerListTile({
    Key? key,
    required this.host,
    required this.enabled,
    required this.statusLabel,
    required this.onEnabledChanged,
    required this.onEdit,
    required this.onDelete,
    this.isSaving = false,
    this.editTooltip = 'Edit',
    this.deleteTooltip = 'Delete',
  }) : super(key: key);

  final String host;
  final bool enabled;
  final String statusLabel;
  final ValueChanged<bool>? onEnabledChanged;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool isSaving;
  final String editTooltip;
  final String deleteTooltip;

  Widget _actions() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: editTooltip,
          onPressed: isSaving ? null : onEdit,
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: deleteTooltip,
          onPressed: isSaving ? null : onDelete,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Switch(
                value: enabled,
                onChanged: isSaving ? null : onEnabledChanged,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Row(
            children: [
              if (statusLabel.isNotEmpty)
                Expanded(
                  child: Text(
                    statusLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                const Spacer(),
              _actions(),
            ],
          ),
        ],
      ),
    );
  }
}
