import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../constants/app_constants.dart';

import '../widgets/tx.dart';
class NoPlotsScreen extends StatefulWidget {
  final VoidCallback onAddPlot;
  final VoidCallback onLogout;
  final VoidCallback? onRefresh;

  const NoPlotsScreen({
    super.key,
    required this.onAddPlot,
    required this.onLogout,
    this.onRefresh,
  });

  @override
  State<NoPlotsScreen> createState() => _NoPlotsScreenState();
}

class _NoPlotsScreenState extends State<NoPlotsScreen> {
  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'No Plots');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              Container(
                width: 120, height: 120,
                decoration: const BoxDecoration(
                  color: AppColors.greenLight, shape: BoxShape.circle),
                child: const Icon(Icons.add_location_alt_outlined,
                    color: AppColors.primary, size: 56),
              ),
              const SizedBox(height: 28),
              const TX('No Plots Yet',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900,
                      color: AppColors.textDark, letterSpacing: -0.5)),
              const SizedBox(height: 12),
              const TX(
                "You're logged in! Add your first plot\nto start monitoring your fields.",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600,
                    color: AppColors.textMedium, height: 1.5),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.greenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.info_outline, color: AppColors.primary, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: TX(
                    'Just registered? Tap Refresh — your plot may still be loading.',
                    style: TextStyle(fontSize: 14, color: AppColors.primary,
                        fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  )),
                ]),
              ),
              const Spacer(),
              if (widget.onRefresh != null) ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: widget.onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    label: const TX('Refresh Plots',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary, width: 2),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      padding: const EdgeInsets.symmetric(vertical: 18),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: widget.onAddPlot,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(40)),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    elevation: 8,
                  ),
                  child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TX('Add My First Plot',
                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                        SizedBox(width: 10),
                        Icon(Icons.add_location_alt_outlined, size: 22),
                      ]),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: widget.onLogout,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textMedium,
                    side: const BorderSide(color: AppColors.borderLight, width: 2),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(40)),
                    padding: const EdgeInsets.symmetric(vertical: 18),
                  ),
                  child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.logout, size: 18),
                        SizedBox(width: 8),
                        TX('Sign Out',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      ]),
                ),
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}
