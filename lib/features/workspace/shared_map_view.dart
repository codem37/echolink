import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../models/pairing_models.dart';
import '../../widgets/echolink_widgets.dart';
import '../../widgets/tactile/tactile.dart';
import '../location/location_model.dart';

/// Shared interactive Map & List View used by both Speak and Listen modes.
/// Displays only real GPS/D1 records from [AppController] and never fabricates data.
class SharedMapView extends StatefulWidget {
  const SharedMapView({
    super.key,
    this.onBackToVoice,
  });

  final VoidCallback? onBackToVoice;

  @override
  State<SharedMapView> createState() => _SharedMapViewState();
}

class _SharedMapViewState extends State<SharedMapView>
    with WidgetsBindingObserver {
  final MapController _mapController = MapController();
  bool _showListView = false;
  double _zoom = 14.0;
  LocationRecord? _selectedRecord;
  String _searchFilter = '';
  Timer? _refreshTimer;
  bool _isForeground = true;
  bool _hasCenteredOnFirstCoord = false;
  bool _userPanned = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AppController>().refreshMapLocations();
    });
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted || !_isForeground) return;
      context.read<AppController>().refreshMapLocations();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground && mounted) {
      context.read<AppController>().refreshMapLocations();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _mapController.dispose();
    super.dispose();
  }

  String _formatUtc(DateTime? dt) {
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  void _zoomBy(double delta, LatLng center) {
    final next = (_zoom + delta).clamp(3.0, 19.0);
    setState(() => _zoom = next);
    try {
      _mapController.move(center, next);
    } catch (_) {}
  }

  void _recenter(LatLng target) {
    try {
      _mapController.move(target, _zoom);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final pair = controller.activePair;
    final user = controller.user;
    final partnerName = (pair != null && user != null)
        ? pair.partnerNameForUid(user.uid)
        : 'Partner';

    final remoteCurrent = controller.remoteCurrentLocation;
    final localCurrent = controller.lastLocationRecord;
    final history = controller.remoteLocationHistory;
    final activePoint = _selectedRecord ?? remoteCurrent ?? localCurrent;

    final filteredHistory = _searchFilter.trim().isEmpty
        ? history
        : history.where((r) {
            final q = _searchFilter.trim().toLowerCase();
            return r.recordedAt.toIso8601String().toLowerCase().contains(q) ||
                r.latitude.toStringAsFixed(5).contains(q) ||
                r.longitude.toStringAsFixed(5).contains(q);
          }).toList(growable: false);

    final mapCenter = activePoint != null
        ? LatLng(activePoint.latitude, activePoint.longitude)
        : const LatLng(20.5937, 78.9629);

    if (activePoint != null && !_hasCenteredOnFirstCoord && !_userPanned) {
      _hasCenteredOnFirstCoord = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _userPanned) return;
        try {
          _mapController.move(
            LatLng(activePoint.latitude, activePoint.longitude),
            _zoom,
          );
        } catch (_) {}
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TactilePanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onBackToVoice != null) ...[
                        IconButton(
                          tooltip: 'Back to Voice Controls',
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: widget.onBackToVoice,
                        ),
                        const SizedBox(width: 4),
                      ],
                      const Icon(
                        Icons.map_rounded,
                        color: AppColors.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Flexible(
                        child: Text(
                          'Live Location Map',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  TactileLatchingKeys<bool>(
                    options: const [
                      (value: false, label: 'Map', icon: Icons.map_outlined),
                      (value: true, label: 'List', icon: Icons.list_rounded),
                    ],
                    selected: _showListView,
                    onChanged: (val) => setState(() => _showListView = val),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TactileWell(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Last upload: ${_formatUtc(controller.lastLocationUploadedAt)} · Pending: ${controller.pendingLocationCount}',
                      style: AppColors.monoStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (controller.locationPermissionStatus != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Background location: ${controller.locationPermissionStatus!.backgroundGranted ? 'Granted' : 'Not granted'}',
                        style: AppColors.monoStyle(
                          fontSize: 12,
                          color: controller
                                  .locationPermissionStatus!.backgroundGranted
                              ? AppColors.success
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                    if (controller.d1QuotaStatus != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'D1 quota: ${controller.d1QuotaStatus!.accountRowsWrittenToday}/${controller.d1QuotaStatus!.dailyWriteLimit} writes (${controller.d1QuotaStatus!.writeUsagePct.toStringAsFixed(1)}% · ${controller.d1QuotaStatus!.warningLevel})',
                        style: AppColors.monoStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (controller.activePair != null &&
                      controller.user != null &&
                      controller.activePair!.roleForUid(controller.user!.uid) ==
                          PairRole.transmitter)
                    TactileKey(
                      isPrimary: !controller.isLocationSharing,
                      backgroundColor: controller.isLocationSharing
                          ? AppColors.danger
                          : AppColors.accent,
                      foregroundColor: AppColors.background,
                      borderColor: controller.isLocationSharing
                          ? AppColors.danger
                          : AppColors.accent,
                      onPressed: controller.isBusy
                          ? null
                          : () {
                              if (controller.isLocationSharing) {
                                controller.stopLocationSharing();
                              } else {
                                controller.startLocationSharing();
                              }
                            },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            controller.isLocationSharing
                                ? Icons.location_off_rounded
                                : Icons.my_location_rounded,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              controller.isLocationSharing
                                  ? 'Stop Sharing'
                                  : 'Share Location',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  StatusPill(
                    label: controller.isLocationSharing
                        ? 'GPS SHARING ON'
                        : 'GPS IDLE',
                    color: controller.isLocationSharing
                        ? AppColors.accent
                        : AppColors.textSecondary,
                    icon: Icons.my_location_rounded,
                  ),
                  StatusPill(
                    label: '${history.length} RECORDS',
                    color: history.isNotEmpty
                        ? AppColors.accent
                        : AppColors.textSecondary,
                  ),
                  TactileKey(
                    onPressed: controller.isLoadingMapLocations
                        ? null
                        : controller.refreshMapLocations,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        controller.isLoadingMapLocations
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded, size: 16),
                        const SizedBox(width: 6),
                        const Flexible(
                          child: Text(
                            'Refresh',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TactileKey(
                    onPressed: controller.openLocationAppSettings,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.settings_outlined, size: 16),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Location Settings',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.android)
                    TactileKey(
                      onPressed: controller.openBatteryOptimizationSettings,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.battery_saver_rounded, size: 16),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Battery Settings',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (controller.locationPermissionStatus != null &&
            !controller.locationPermissionStatus!.foregroundGranted &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS)) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(
                    Icons.location_disabled_rounded,
                    color: AppColors.danger,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Location permission is not granted on this device. Grant location access to show your own position.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                    ),
                    onPressed: controller.requestLocationPermission,
                    child: const Text('Grant'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (controller.locationError != null) ...[
          TactilePanel(
            borderColor: AppColors.danger,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(Icons.gps_off_rounded, color: AppColors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    controller.locationError!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (controller.mapLocationError != null) ...[
          TactilePanel(
            borderColor: AppColors.danger,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: AppColors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    controller.mapLocationError!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.danger,
                    ),
                  ),
                ),
                TactileKey(
                  minHeight: 40,
                  onPressed: controller.refreshMapLocations,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!_showListView) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: 320,
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: mapCenter,
                      initialZoom: activePoint != null ? _zoom : 4.0,
                      minZoom: 3.0,
                      maxZoom: 19.0,
                      onPositionChanged: (_, hasGesture) {
                        if (hasGesture) {
                          _userPanned = true;
                        }
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.echolink.app.echolink',
                      ),
                      if (history.length >= 2)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: history
                                  .map((e) => LatLng(e.latitude, e.longitude))
                                  .toList(growable: false),
                              color: AppColors.accent.withValues(alpha: 0.7),
                              strokeWidth: 3.5,
                            ),
                          ],
                        ),
                      MarkerLayer(
                        markers: [
                          if (remoteCurrent != null)
                            Marker(
                              point: LatLng(
                                remoteCurrent.latitude,
                                remoteCurrent.longitude,
                              ),
                              width: 96,
                              height: 58,
                              child: GestureDetector(
                                onTap: () => setState(
                                  () => _selectedRecord = remoteCurrent,
                                ),
                                child: _LabeledMapMarker(
                                  label: partnerName,
                                  color: AppColors.partner,
                                  icon: Icons.location_on_rounded,
                                ),
                              ),
                            ),
                          if (localCurrent != null)
                            Marker(
                              point: LatLng(
                                localCurrent.latitude,
                                localCurrent.longitude,
                              ),
                              width: 96,
                              height: 58,
                              child: GestureDetector(
                                onTap: () => setState(
                                  () => _selectedRecord = localCurrent,
                                ),
                                child: const _LabeledMapMarker(
                                  label: 'You',
                                  color: AppColors.accent,
                                  icon: Icons.my_location_rounded,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  Positioned(
                    right: 12,
                    top: 12,
                    child: Column(
                      children: [
                        _MapControlButton(
                          tooltip: 'Zoom in',
                          icon: Icons.add_rounded,
                          onPressed: () => _zoomBy(1.0, mapCenter),
                        ),
                        const SizedBox(height: 6),
                        _MapControlButton(
                          tooltip: 'Zoom out',
                          icon: Icons.remove_rounded,
                          onPressed: () => _zoomBy(-1.0, mapCenter),
                        ),
                        const SizedBox(height: 6),
                        _MapControlButton(
                          tooltip: 'Recenter',
                          icon: Icons.center_focus_strong_rounded,
                          onPressed: () => _recenter(mapCenter),
                        ),
                      ],
                    ),
                  ),
                  if (activePoint == null && !controller.isLoadingMapLocations)
                    Center(
                      child: Container(
                        margin: const EdgeInsets.all(20),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.background.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Text(
                          'No live coordinates available yet.\nStart GPS sharing on Person A or tap Refresh.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TactilePanel(
            padding: const EdgeInsets.all(16),
            child: activePoint == null
                ? const Text(
                    'Location Information: Waiting for first verified coordinate.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$partnerName / Active Marker',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TactileWell(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Coordinates: ${activePoint.latitude.toStringAsFixed(5)}, ${activePoint.longitude.toStringAsFixed(5)}',
                              style: AppColors.monoStyle(fontSize: 13),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Accuracy: ±${activePoint.accuracy.toStringAsFixed(1)} m · Recorded: ${_formatUtc(activePoint.recordedAt)}',
                              style: AppColors.monoStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ] else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Filter by coordinate or UTC timestamp...',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (v) => setState(() => _searchFilter = v),
                  ),
                  const SizedBox(height: 8),
                Text(
                  'Last upload: ${_formatUtc(controller.lastLocationUploadedAt)} · Pending: ${controller.pendingLocationCount}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (controller.locationPermissionStatus != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Background location: ${controller.locationPermissionStatus!.backgroundGranted ? 'Granted' : 'Not granted'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: controller.locationPermissionStatus!.backgroundGranted
                          ? AppColors.success
                          : AppColors.textSecondary,
                    ),
                  ),
                ],
                if (controller.d1QuotaStatus != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'D1 quota: ${controller.d1QuotaStatus!.accountRowsWrittenToday}/${controller.d1QuotaStatus!.dailyWriteLimit} writes (${controller.d1QuotaStatus!.writeUsagePct.toStringAsFixed(1)}% · ${controller.d1QuotaStatus!.warningLevel})',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                  if (filteredHistory.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'No matching D1 location records found.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filteredHistory.length,
                      separatorBuilder: (_, __) => const Divider(height: 12),
                      itemBuilder: (context, index) {
                        final item = filteredHistory[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.location_on_outlined,
                            color: AppColors.accent,
                          ),
                          title: Text(
                            '${item.latitude.toStringAsFixed(5)}, ${item.longitude.toStringAsFixed(5)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '±${item.accuracy.toStringAsFixed(1)} m · ${_formatUtc(item.recordedAt)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            setState(() {
                              _selectedRecord = item;
                              _showListView = false;
                            });
                            _recenter(LatLng(item.latitude, item.longitude));
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.background.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: AppColors.border),
      ),
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 18, color: AppColors.textPrimary),
        onPressed: onPressed,
      ),
    );
  }
}

class _LabeledMapMarker extends StatelessWidget {
  const _LabeledMapMarker({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.background.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
        Icon(icon, color: color, size: 28),
      ],
    );
  }
}
