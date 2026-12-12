#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Charity::Shop;

my @cases = (
    [ 1, "\x0b" x 20, 'Hi There',
      'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7' ],
    [ 2, 'Jefe', 'what do ya want for nothing?',
      '5bdcc146bf60754e6a04242' . '6089575c75a003f089d2739839dec58b964ec3843' ],
    [ 3, "\xaa" x 20, "\xdd" x 50,
      '773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe' ],
    [ 4, join('', map { chr } 1 .. 25), "\xcd" x 50,
      '82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b' ],
    [ 5, "\x0c" x 20, 'Test With Truncation',
      'a3b61674' . '73100ee06e0c796c2955552b' ],
    [ 6, "\xaa" x 131, 'Test Using Larger Than Block-Size Key - Hash Key First',
      '60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c51405' . '46040f0ee37f54' ],
    [ 7, "\xaa" x 131,
      'This is a test using a larger than block-size key and a larger than block-size data. '
      . 'The key needs to be hashed before being used by the HMAC algorithm.',
      '9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2' ],
);

for my $case (@cases) {
    my ($number, $key, $message, $want) = @$case;
    my $mac = Charity::Shop::_hmac_sha256($key, $message);
    is(substr($mac, 0, length $want), $want, "RFC 4231 test case $number");
}

done_testing;
