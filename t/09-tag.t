#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use ShopTest;

my $key  = ('01234' . '56789abcdef') x 2;
my $max  = '18446' . '74407' . '37095' . '51615';
my $past = '18446' . '74407' . '37095' . '51616';
my $big  = '1' . ('0' x 20);
my $shop = Charity::Shop->open(dir => ShopTest::dir(), key => $key, clock => sub { 1_000 });

is($shop->_tag(42), 'CS1-42-cc334c6e944c72276e207a1012237efd', 'the tag of item 42 under a fixed key');
is($shop->_tag(0 + $max), "CS1-$max-" . mac("CS1-$max"),
    'the tag of the largest id');

sub mac {
    my ($text, $with) = @_;
    return substr Charity::Shop::_hmac_sha256($with // $key, $text), 0, 32;
}

sub code {
    my ($tag) = @_;
    state $scan = 0;
    return $shop->scan($tag, 'sorted', 'tag-' . ++$scan)->{code};
}

my @items = $shop->donate(items => [map { { category => 'books', grade => 'good', price => 150 } } 1 .. 50]);
my $item  = $items[41];
is($item->{id}, 42, 'the forty-second item is item 42');
is($item->{tag}, 'CS1-42-cc334c6e944c72276e207a1012237efd', 'a donation gives each item its tag');
is($items[0]{tag}, 'CS1-1-' . mac('CS1-1'), 'the mac is of the text before it');

my $tag = $item->{tag};
my $flips = 0;
for my $at (0 .. length($tag) - 1) {
    for my $bit (0 .. 7) {
        my $altered = $tag;
        substr($altered, $at, 1) = chr(ord(substr $tag, $at, 1) ^ (1 << $bit));
        $flips++;
        is(code($altered), 'bad_tag', "bit $bit of character $at flipped is refused") or diag $altered;
    }
}
is($flips, 8 * length $tag, 'every bit of every character was flipped');
is($shop->item(42)->{place}, 'donated', 'and item 42 has not moved');

my %refused = (
    'uppercase hex'            => 'CS1-42-' . uc mac('CS1-42'),
    'a leading zero'           => 'CS1-042-' . mac('CS1-42'),
    'a leading zero, signed'   => 'CS1-042-' . mac('CS1-042'),
    'id zero'                  => 'CS1-0-' . mac('CS1-0'),
    'a fourth part'            => "$tag-00",
    'a fourth part, empty'     => "$tag-",
    'an unknown version'       => 'CS2-42-' . mac('CS2-42'),
    'a lowercase version'      => 'cs1-42-' . mac('cs1-42'),
    'no version'               => '-42-' . mac('-42'),
    'no id'                    => 'CS1--' . mac('CS1-'),
    'no mac'                   => 'CS1-42-',
    'two parts'                => 'CS1-42',
    'a short mac'              => substr($tag, 0, -1),
    'a long mac'               => $tag . '0',
    'the whole mac'            => 'CS1-42-' . Charity::Shop::_hmac_sha256($key, 'CS1-42'),
    'a letter in the id'       => 'CS1-4a-' . mac('CS1-4a'),
    'a sign in the id'         => 'CS1-+42-' . mac('CS1-+42'),
    'a space before'           => " $tag",
    'a newline after'          => "$tag\n",
    'an id of 21 digits'       => "CS1-$big-" . mac("CS1-$big"),
    'an id past 64 bits'       => "CS1-$past-" . mac("CS1-$past"),
    'the empty string'         => '',
    'a wide character'         => "CS1-42-\x{263a}" . substr(mac('CS1-42'), 1),
    'a mac of another key'     => 'CS1-42-' . mac('CS1-42', 'another key of thirty-two bytes!!'),
    'a mac of another item'    => 'CS1-42-' . mac('CS1-43'),
);
is(code($refused{$_}), 'bad_tag', "$_ is refused") for sort keys %refused;
{
    no warnings 'uninitialized';
    is(code(undef), 'bad_tag', 'undef is refused');
}
is($shop->item(42)->{place}, 'donated', 'item 42 has still not moved');

is(code($shop->_tag(51)), 'no_item', 'a signed tag for an item that was never donated is no_item');
is(code($shop->_tag(0 + $max)), 'no_item', 'so is one for the largest id');

my $result = $shop->scan($tag, 'sorted', 'tag-good');
ok($result->{ok}, 'the tag as it was made is accepted');
is($result->{id}, 42, 'and the result names the item');
is($result->{place}, 'sorted', 'and its place');
is($shop->item(42)->{place}, 'sorted', 'item 42 is sorted');

my $other = Charity::Shop->open(dir => ShopTest::dir(), key => 'another key of thirty-two bytes!!', clock => sub { 1_000 });
my ($theirs) = $other->donate(items => [{ category => 'books', grade => 'good', price => 150 }]);
isnt($theirs->{tag}, $items[0]{tag}, 'another key gives item 1 another tag');
is($other->scan($items[0]{tag}, 'sorted', 'x-1')->{code}, 'bad_tag', 'a tag made with another key is refused');

for my $case ([[], q{no key}], [[key => undef], q{an undefined key}], [[key => q{}], q{an empty key}], [[key => q{x} x 31], q{a key of 31 bytes}]) {
    my ($with, $name) = @$case;
    ok(!eval { Charity::Shop->open(dir => ShopTest::dir(), @$with); 1 }, "open with $name croaks");
    like($@, qr/a key is needed|at least 32 bytes/, "and the message for $name says what is wanted");
}
ok(eval { Charity::Shop->open(dir => ShopTest::dir(), key => 'x' x 32); 1 }, 'a key of 32 bytes opens') or diag $@;
ok(eval { Charity::Shop->open(dir => ShopTest::dir(), key => 'x' x 200); 1 }, 'so does a key of 200 bytes') or diag $@;
ok(!eval { Charity::Shop->open(dir => ShopTest::dir(), key => "\x{263a}" x 40); 1 }, 'a key is bytes, and a wide character croaks');

done_testing;
