use strict;
use warnings;
use Test::More;
use CHI::Driver::Memcached;

# Capture the actual client arguments without requiring a server or client.
{
    package Local::Client;
    sub set {
        my $self = shift;
        $self->{call} = [ 'set', @_ ];
        return $self->{set_result};
    }
    sub delete {
        my $self = shift;
        $self->{call} = [ 'delete', @_ ];
        return $self->{delete_result};
    }

    package Local::Driver;
    use Moose;
    extends 'CHI::Driver::Memcached';
    sub _build_contained_cache {
        return bless { set_result => 1, delete_result => 1 }, 'Local::Client';
    }
}

my $cache = CHI->new(
    driver => '+Local::Driver', expires_on_backend => 1, on_set_error => 'die',
);
my $client = $cache->memd;
$cache->store( 'k', 'v' );
is_deeply( $client->{call}, [qw(set k v)], 'omit exptime for unlimited storage' );

for my $ttl ( 0, -1, -0.5 ) {
    $cache->store( 'k', 'v', $ttl );
    is_deeply( $client->{call}, [qw(delete k)], "TTL $ttl invalidates the old key" );
}

for my $case ( [ 0.1, 1 ], [ 1, 1 ], [ 1.25, 2 ],
    [ 2_591_999, 2_591_999 ], [ 2_592_000, 2_592_000 ] ) {
    my ( $ttl, $seconds ) = @$case;
    $cache->store( 'k', 'v', $ttl );
    is_deeply( $client->{call}, [ 'set', 'k', 'v', $seconds ],
        "relative TTL $ttl" );
}

for my $ttl ( 2_592_001, 2_678_400 ) {
    my $before = time;
    $cache->store( 'k', 'v', $ttl );
    my $expiration = $client->{call}[3];
    ok( $expiration >= $before + $ttl && $expiration <= time + $ttl,
        "TTL $ttl converted to Unix time" );
}

$client->{delete_result} = '';
eval { $cache->set( 'missing', 'value', 'now' ) };
is( $@, '', 'deleting an absent key is harmless' );
for my $failure ( 0, undef ) {
    $client->{delete_result} = $failure;
    eval { $cache->set( 'key', 'value', 'now' ) };
    like( $@, qr/error during cache set .*memcached delete failed/i,
        'delete error reaches on_set_error' );

    $client->{set_result} = $failure;
    eval { $cache->set( 'key', 'value', 60 ) };
    like( $@, qr/error during cache set .*memcached set failed/i,
        'failed set reaches on_set_error' );
}

done_testing();
