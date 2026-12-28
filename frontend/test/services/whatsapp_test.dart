import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/services/whatsapp.dart';

void main() {
  test('the WhatsApp number: whatsapp_no first, then mobile_no, as 91 + 10 digits', () {
    expect(whatsappPhone('98765 43210', '9123456789'), '919876543210');
    expect(whatsappPhone(null, '+91-91234-56789'), '919123456789');
    expect(whatsappPhone('', '09123456789'), '919123456789');
    expect(whatsappPhone('12345', '7012345678'), '917012345678', reason: 'a bad whatsapp_no falls back');
    expect(whatsappPhone('5123456789', null), isNull, reason: 'Indian mobiles start 6-9');
    expect(whatsappPhone('02212345678', '123'), isNull);
    expect(whatsappPhone(null, null), isNull);
  });

  test('the wa.me link carries the message and the public link', () {
    expect(whatsappUrl('919876543210', 'Receipt R1 & thanks', link: 'https://x.in/r/ab').toString(),
        'https://wa.me/919876543210?text=Receipt%20R1%20%26%20thanks%0Ahttps%3A%2F%2Fx.in%2Fr%2Fab');
    expect(whatsappUrl(null, 'Hi').toString(), 'https://wa.me/?text=Hi');
  });
}
