package main

import (
	"errors"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

type deployment struct {
	addr       string
	publicHost string
	render     bool
}

var renderCommit = regexp.MustCompile(`^[a-f0-9]{40}$`)
var renderHost = regexp.MustCompile(`^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.onrender\.com$`)

// Only a fully configured Render web service binds a non-loopback interface.
// Never derive the public origin from a request or a forwarding header.
func serverMode(env func(string) string) (deployment, error) {
	port, origin := env("PORT"), env("PUBLIC_ORIGIN")
	if env("RENDER") == "true" {
		host := env("RENDER_EXTERNAL_HOSTNAME")
		canonical := "https://" + host
		if !renderHost.MatchString(host) || env("RENDER_EXTERNAL_URL") != canonical || (origin != "" && origin != canonical) {
			return deployment{}, errors.New("Render needs a matching RENDER_EXTERNAL_HOSTNAME and HTTPS RENDER_EXTERNAL_URL. Leave PUBLIC_ORIGIN unset or use that exact URL.")
		}
		if n, err := strconv.ParseUint(port, 10, 16); err != nil || n == 0 {
			return deployment{}, errors.New("Render requires a valid PORT")
		}
		return deployment{addr: "0.0.0.0:" + port, publicHost: host, render: true}, nil
	}

	if port == "" {
		port = "8787"
	}
	mode := deployment{addr: "127.0.0.1:" + port}
	if origin != "" {
		u, err := url.Parse(origin)
		if err != nil || u.Scheme != "https" || u.Host == "" || u.Path != "" {
			return deployment{}, errors.New("Use an HTTPS origin with no trailing slash")
		}
		mode.publicHost = u.Host
	}
	return mode, nil
}

func (d deployment) checkOwner(ready bool) error {
	if !ready && (d.render || d.publicHost != "") {
		return errors.New("Finish local account setup before enabling public service")
	}
	return nil
}

func renderHTTPS(r *http.Request, host string) bool {
	if host == "" {
		return false
	}
	proto := r.Header.Values("X-Forwarded-Proto")
	if len(proto) == 0 {
		if r.TLS == nil {
			return false
		}
	} else if len(proto) != 1 || proto[0] != "https" {
		return false
	}
	origins := r.Header.Values("Origin")
	return len(origins) == 0 || len(origins) == 1 && strings.EqualFold(origins[0], "https://"+host)
}

func databaseConfig(dsn string, render bool) (*pgxpool.Config, error) {
	if render {
		u, err := url.Parse(dsn)
		if err != nil || (u.Scheme != "postgresql" && u.Scheme != "postgres") || u.Hostname() == "" || u.Query().Get("sslmode") != "verify-full" {
			return nil, errors.New("Render requires a PostgreSQL DATABASE_URL with sslmode=verify-full")
		}
	}
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		// pgx parse errors can include the connection string.
		return nil, errors.New("Invalid database configuration")
	}
	c := cfg.ConnConfig
	if render || (c.Host != "127.0.0.1" && c.Host != "localhost") {
		if c.TLSConfig == nil || c.TLSConfig.InsecureSkipVerify || len(c.Fallbacks) > 0 {
			return nil, errors.New("Remote databases require sslmode=verify-full and a trusted certificate")
		}
	}
	cfg.MaxConns = 6
	if render {
		// The Supabase session pooler supports pgx's prepared statements and
		// pipelined batches. The shared transaction endpoint does not.
		if strings.HasSuffix(strings.ToLower(c.Host), ".pooler.supabase.com") && c.Port == 6543 {
			return nil, errors.New("Use the Supabase session pooler on port 5432")
		}
		cfg.MaxConns = 3
		cfg.MinConns = 0
		cfg.MinIdleConns = 0
	}
	c.ConnectTimeout = 10 * time.Second
	return cfg, nil
}
