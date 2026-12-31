package CHI::Driver::Memcached::Base;

use CHI;
use Carp;
use Class::Load;
use Moose;
use POSIX qw(ceil);
use strict;
use warnings;

has 'memd'        => ( is => 'ro', init_arg => undef );
has 'memd_class'  => ( is => 'ro' );
has 'memd_params' => ( is => 'ro' );

extends 'CHI::Driver::Base::CacheContainer';

use constant MAX_RELATIVE_TTL => 30 * 24 * 60 * 60;

# Unsupported methods
#
__PACKAGE__->declare_unsupported_methods(
    qw(dump_as_hash get_keys get_namespaces is_empty clear purge));

__PACKAGE__->meta->make_immutable();

sub BUILD {
    my ( $self, $params ) = @_;

    $self->{memd_params} ||= $self->non_common_constructor_params($params);
    $self->{memd_params}->{namespace} ||= $self->{namespace} . ":";
    $self->{memd} = $self->{_contained_cache} = $self->_build_contained_cache;
    $self->{max_key_length} = 248 - length( $self->{namespace} )
      if !defined( $self->{max_key_length} );
}

sub _build_contained_cache {
    my ($self) = @_;

    Class::Load::load_class( $self->memd_class );
    return $self->memd_class->new( $self->memd_params );
}

# CHI supplies a relative duration. Memcached reserves zero for "never"
# and interprets values above 30 days as Unix timestamps (RT #106092).
sub store {
    my ( $self, $key, $data, $ttl ) = @_;
    my $memd = $self->memd;
    my @exptime;
    if ( defined $ttl ) {
        if ( $ttl <= 0 ) {
            # The key is already transformed. Calling CHI's remove here
            # would transform it again. A missing key is already expired.
            my $deleted = $memd->delete($key);
            # A miss returns the empty string. Cache::Memcached returns
            # numeric zero when it cannot obtain a socket.
            croak "memcached delete failed"
              unless defined($deleted) && ( $deleted || $deleted eq '' );
            return 1;
        }

        # Older CHI versions can pass fractional seconds.
        my $seconds = ceil($ttl);
        push @exptime, $seconds > MAX_RELATIVE_TTL ? time() + $seconds : $seconds;
    }

    $memd->set( $key, $data, @exptime ) or croak "memcached set failed";
    return 1;
}

# Memcached supports fast multiple get
#

sub fetch_multi_hashref {
    my ( $self, $keys ) = @_;
    croak "must specify keys" unless defined($keys);

    return $self->memd->get_multi(@$keys);
}

1;
