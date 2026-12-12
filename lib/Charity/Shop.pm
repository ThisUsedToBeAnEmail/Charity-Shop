package Charity::Shop;

use 5.010;
use strict;
use warnings;

our $VERSION = '0.01';

require XSLoader;
XSLoader::load('Charity::Shop', $VERSION);

1;

__END__

=head1 NAME

Charity::Shop - the items of a charity shop, from the donation to the sale

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use Charity::Shop;

    my $shop = Charity::Shop->open(
        dir   => '/var/shop',
        key   => $key,
        clock => sub { time },
    );

    my @items = $shop->donate(bags => 2, items => [
        { category => 'books', grade => 'good', price => 150 },
        { category => 'coats', grade => 'fair', price => 600 },
    ]);

    my $scanned = $shop->scan($items[0]{tag}, 'sorted', 'till1-000017');
    print "item $scanned->{id} is now $scanned->{place}\n" if $scanned->{ok};

    my $item   = $shop->item($items[0]{id});
    my $counts = $shop->counts;

=head1 DESCRIPTION

Charity::Shop keeps every item given to one charity shop. An item is donated,
given a signed tag, and scanned from place to place until it is sold or goes
to the rag merchant. At every moment an item is in exactly one place.

A shop lives in a directory. Every process that opens the same directory sees
the same shop, so a web application may run as many workers as it likes over
one shop. A change is written to a log in the directory and synced to disk
before the caller is told yes, and the shop is built again from that log when
it is opened. A worker that is killed, at any point, leaves the shop whole for
the others.

Money is whole pence. Time is whole seconds, read from a clock the caller
gives, so a test or a simulation sets the time itself.

=head1 PLACES

An item is in one of seven places.

    donated   in the back room, in its bag
    sorted    in the back room, with a category and a grade
    steamed   in the back room
    priced    in the back room, priced and tagged
    floor     on the shop floor
    sold      gone, sold
    rag       gone, to the rag merchant

A scan names the place an item goes to. These are the moves a shop allows.

    donated to sorted               scan 'sorted'
    sorted  to steamed              scan 'steamed'
    sorted  to priced               scan 'priced'
    steamed to priced               scan 'priced'
    priced  to floor                scan 'floor'
    floor   to sold                 scan 'sold'
    floor   to floor, reduced       scan 'reduced'
    floor   to rag                  scan 'rag'
    donated, sorted, steamed
    or priced to rag                scan 'rag'

C<reduced> keeps an item on the floor, marks it reduced and halves its price,
rounding down to a whole penny. An item is reduced once.

=head1 METHODS

=head2 open

    my $shop = Charity::Shop->open(dir => $dir, key => $key, clock => $code);

Opens the shop kept in C<$dir>, a directory that exists. The first process to
open it reads the log there and builds the shop from it. A new directory gives
an empty shop.

C<key> is the secret that signs the tags, as bytes, 32 or more of them. It is
held in memory and is written nowhere. Every process that opens one shop gives
the same key.

C<clock> is a code reference that returns the time as a whole number of
seconds, zero or more. It is called once for each donation and each scan.
With no clock the time is the machine's own.

Croaks when C<dir> or C<key> is missing, when the key is under 32 bytes, and
when the log in the directory is not a shop log.

=head2 donate

    my @items = $shop->donate(bags => 2, items => [
        { category => 'books', grade => 'good', price => 150 },
    ]);

Takes a donation of one item or more and returns a list with one hash
reference for each, in the order given. Each is the item as L</item> returns
it, with one more key, C<tag>, the text to print on the item's tag.

C<bags> is the number of bags the donation came in, 0 to 65535, and 1 if left
out. C<category> and C<grade> are each 1 to 31 bytes of text. C<price> is in
whole pence.

A donation is taken whole. When the shop has room for only some of the items
it takes none, returns an empty list, and L</code> gives C<full>.

=head2 scan

    my $scanned = $shop->scan($tag, 'sorted', $scan_id);

Scans a tag to move its item to a place. C<$scan_id> is an id the scanning
device makes for this one scan, 1 to 255 bytes, such as the name of the till
and a counter.

Returns a hash reference.

    ok          1 when the scan counted, 0 when it was refused
    code        'ok', or why it was refused
    duplicate   1 when this scan id had counted before
    id          the item's id, when the tag is good
    place       the place the item is in now, when there is such an item

A scan id counts once. When the same scan arrives a second time, because a
device sent it again, the answer is C<ok> with C<duplicate> set and the item
stays where the first scan put it.

The refusals are these.

    bad_tag    the tag is not one this shop made
    no_item    the tag is good and the shop has no such item
    bad_move   the item may not go from where it is to that place
    full       the shop has no room

Croaks when the place is not a name from L</PLACES> or C<reduced>, and when
the scan id is empty or over 255 bytes.

=head2 item

    my $item = $shop->item($id);

Returns the item with that id as a hash reference, or undef when there is
none.

    id          the item's id, a whole number from 1
    category    as it was donated
    grade       as it was donated
    price       in whole pence, as it stands now
    bags        the number of bags its donation came in
    place       the place it is in
    reduced     1 once it has been reduced
    donated     the time it was donated
    moved       the time of its last move

=head2 counts

    my $counts = $shop->counts;

Returns a hash reference of place name to the number of items there. All
seven places are present, so the values add up to the number of items ever
donated.

=head2 places

    my @places = Charity::Shop->places;

The seven place names, in the order an item passes through them: C<donated>,
C<sorted>, C<steamed>, C<priced>, C<floor>, C<sold>, C<rag>.

=head2 scans

    my @scans = Charity::Shop->scans;

The names L</scan> takes: the seven places and C<reduced>.

=head2 code

    my $code = $shop->code;

The code of the last donation or scan made through this object: C<ok>,
C<bad_tag>, C<no_item>, C<bad_move> or C<full>.

=head2 close

    $shop->close;

Closes the shop in this process. It is also closed when the object goes out
of scope. Other processes carry on.

=head1 THE TAG

A tag is a line of text.

    CS1-42-cc334c6e944c72276e207a1012237efd

C<CS1> is the format, C<42> is the item's id, and the last part is the first
16 bytes of the HMAC-SHA-256 of C<CS1-42> under the shop's key, as 32
lowercase hex digits. Only a holder of the key can make a tag the shop will
take, and one item has exactly one tag.

=head1 THE DIRECTORY

A shop keeps three files in its directory.

    shop.log      every donation and every move, in order
    shop.region   the shop as it stands, shared by the processes that have it open
    shop.open     held for a moment by each process as it opens

C<shop.log> is the record. Keep it, and copy it to keep a copy of the shop.
The other two are made again from it.

=head1 SIZES

A shop holds 65,536 items. A category and a grade are each up to 31 bytes, a
price is up to 4,294,967,295 pence, and a scan id is up to 255 bytes.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to
C<bug-charity-shop at rt.cpan.org>, or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Charity-Shop>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Charity::Shop

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The MIT License

=cut
