// network-location tells which network location this machine is at.
//
// A location matches when one of its prefixes holds the address this machine
// would send from: the kernel picks the source address for a UDP socket
// connected to an address inside the prefix, and no packet leaves. That also
// works on the TermuxPP phones, where Android denies route and address dumps
// to apps. A prefix can ask for a DNS TXT answer from a server on that
// network as well, for prefixes common enough to collide with other networks.
//
// Usage:
//
//	network-location [-v]           print the current location
//	network-location [-v] is NAME   exit 0 when at NAME, 1 otherwise
//
// The locations come from $NETWORK_LOCATION_CONFIG, or else
// $XDG_CONFIG_HOME/network-location/config.json.
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"time"
)

type dnsCheck struct {
	Server string `json:"server"`
	Name   string `json:"name"`
	Expect string `json:"expect"`
}

type prefixCheck struct {
	CIDR string    `json:"cidr"`
	DNS  *dnsCheck `json:"dns,omitempty"`
}

type location struct {
	Name     string        `json:"name"`
	Prefixes []prefixCheck `json:"prefixes"`
}

type config struct {
	Default   string     `json:"default"`
	Locations []location `json:"locations"`
}

var verbose bool

func logf(format string, args ...any) {
	if verbose {
		fmt.Fprintf(os.Stderr, format+"\n", args...)
	}
}

func configPath() string {
	if p := os.Getenv("NETWORK_LOCATION_CONFIG"); p != "" {
		return p
	}
	dir := os.Getenv("XDG_CONFIG_HOME")
	if dir == "" {
		home, _ := os.UserHomeDir()
		dir = filepath.Join(home, ".config")
	}
	return filepath.Join(dir, "network-location", "config.json")
}

// sourceInPrefix reports whether the address the kernel would send from,
// towards the first host of the prefix, lies inside the prefix.
func sourceInPrefix(cidr string) bool {
	prefix, err := netip.ParsePrefix(cidr)
	if err != nil {
		logf("  %s: invalid prefix: %v", cidr, err)
		return false
	}
	prefix = prefix.Masked()
	target := prefix.Addr().Next()
	conn, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(netip.AddrPortFrom(target, 9)))
	if err != nil {
		logf("  %s: no route (%v)", cidr, err)
		return false
	}
	defer conn.Close()
	src := conn.LocalAddr().(*net.UDPAddr).AddrPort().Addr().Unmap().WithZone("")
	inside := prefix.Contains(src)
	logf("  %s: source %s inside=%t", cidr, src, inside)
	return inside
}

func txtMatches(check *dnsCheck) bool {
	server := net.JoinHostPort(check.Server, "53")
	resolver := &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, _, _ string) (net.Conn, error) {
			var d net.Dialer
			return d.DialContext(ctx, "udp", server)
		},
	}
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()
	answers, err := resolver.LookupTXT(ctx, check.Name+".")
	if err != nil {
		logf("  TXT %s @%s: %v", check.Name, check.Server, err)
		return false
	}
	for _, answer := range answers {
		if answer == check.Expect {
			logf("  TXT %s @%s: %q ok", check.Name, check.Server, answers)
			return true
		}
	}
	logf("  TXT %s @%s: %q mismatch", check.Name, check.Server, answers)
	return false
}

func detect(cfg config) string {
	for _, loc := range cfg.Locations {
		logf("%s:", loc.Name)
		for _, check := range loc.Prefixes {
			if sourceInPrefix(check.CIDR) && (check.DNS == nil || txtMatches(check.DNS)) {
				return loc.Name
			}
		}
	}
	return cfg.Default
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: network-location [-v] [is NAME]")
	os.Exit(2)
}

func main() {
	args := os.Args[1:]
	for len(args) > 0 && (args[0] == "-v" || args[0] == "--verbose") {
		verbose = true
		args = args[1:]
	}
	if len(args) > 0 && (args[0] == "-h" || args[0] == "--help") {
		usage()
	}

	raw, err := os.ReadFile(configPath())
	if err != nil {
		fmt.Fprintf(os.Stderr, "network-location: %v\n", err)
		os.Exit(2)
	}
	var cfg config
	if err := json.Unmarshal(raw, &cfg); err != nil {
		fmt.Fprintf(os.Stderr, "network-location: %s: %v\n", configPath(), err)
		os.Exit(2)
	}

	current := detect(cfg)
	switch {
	case len(args) == 0 || (len(args) == 1 && args[0] == "show"):
		fmt.Println(current)
	case len(args) == 2 && args[0] == "is":
		logf("=> %s", current)
		if current != args[1] {
			os.Exit(1)
		}
	default:
		usage()
	}
}
