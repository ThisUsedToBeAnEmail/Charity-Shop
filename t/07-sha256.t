#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Charity::Shop;

my @cases = (
    [ 'abc', 'abc',
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' ],
    [ 'the 448 bit message', 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1' ],
    [ 'a million a', 'a' x 1_000_000,
      'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0' ],
    [ 'the empty message', '',
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' ],
    [ '55 bytes, the most that pad into one block', 'a' x 55,
      '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318' ],
    [ '56 bytes, the fewest that need a second block', 'a' x 56,
      'b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a' ],
    [ '64 bytes, one whole block', 'a' x 64,
      'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb' ],
    [ '65 bytes', 'a' x 65,
      '635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0' ],
);

is(Charity::Shop::_sha256($_->[1]), $_->[2], "SHA-256 of $_->[0]") for @cases;

done_testing;
