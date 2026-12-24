import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/domain/models/orders.dart';
import 'package:order_booking_app/presentation/providers/viewModel_provider.dart';
import 'package:order_booking_app/screens/print_preview_screen.dart';
import 'package:order_booking_app/services/print/invoice_pdf.dart';

/// Order slip on A4/A5 (services/print/invoice_pdf.dart).
class OrderPrintPreviewPage extends ConsumerWidget {
  final Order order;
  final int orderNumber;

  const OrderPrintPreviewPage({super.key, required this.order, required this.orderNumber});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      MultiOrderPrintPreviewPage(orders: [order], orderNumbers: [orderNumber]);
}

/// Several order slips in one document, a page (or more) each.
class MultiOrderPrintPreviewPage extends ConsumerWidget {
  final List<Order> orders;
  final List<int> orderNumbers;

  const MultiOrderPrintPreviewPage({super.key, required this.orders, required this.orderNumbers});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.read(settingsProvider);
    final numbers = [for (var i = 0; i < orders.length; i++) i < orderNumbers.length ? orderNumbers[i] : 0];
    return PrintPreviewScreen(
      title: orders.length == 1 ? 'Order #${numbers.first}' : '${orders.length} orders',
      fileName: orders.length == 1 ? 'order-${numbers.first}.pdf' : 'orders.pdf',
      build: (format, logo) => InvoicePdf.orderSlips(orders, numbers, settings, format, logo: logo),
    );
  }
}
