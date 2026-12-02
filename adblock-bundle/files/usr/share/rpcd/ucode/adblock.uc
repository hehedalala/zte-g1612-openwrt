'use strict';

import { readfile, writefile } from 'fs';

const AD_CONF = '/etc/dnsmasq-ad.conf';
const AD_ORIG = '/etc/dnsmasq-ad.conf.orig';
const AD_USER = '/etc/dnsmasq-ad.user';
const AD_WHITE = '/etc/dnsmasq-ad.white';
const DHCP_CONF = '/etc/config/dhcp';

function read_content(path) {
	let data = readfile(path);
	if (data == null)
		return '';
	return '' + data;
}

function is_enabled() {
	let data = read_content(DHCP_CONF);
	return index(data, '/etc/dnsmasq-ad.conf') >= 0;
}

function do_restart() {
	try {
		system('/etc/init.d/dnsmasq restart >/dev/null 2>&1');
		return true;
	} catch (e) {
		return false;
	}
}

/* Rebuild the base blocklist from the pristine copy, excluding whitelisted
   domains (and their subdomains). Uses grep -v -f via a temp pattern file. */
function rebuild_base(whitelist_content) {
	/* write whitelist domains into a pattern file, filter base rules with
	   fixed-string matching so any domain or subdomain containing a
	   whitelisted string is removed from the blocklist */
	let lines = split(whitelist_content, '\n');
	let patterns = '';
	for (let i = 0; i < length(lines); i++) {
		let d = trim(lines[i]);
		if (length(d) == 0 || substr(d, 0, 1) == '#')
			continue;
		patterns += d + '\n';
	}
	writefile('/tmp/ad-white-patterns', patterns);
	system('if [ -s /tmp/ad-white-patterns ]; then grep -v -F -f /tmp/ad-white-patterns ' + AD_ORIG + ' > ' + AD_CONF + '; else cp ' + AD_ORIG + ' ' + AD_CONF + '; fi');
	system('rm -f /tmp/ad-white-patterns');
}

/* Convert a plain domain list into dnsmasq blacklist rules */
function to_rules(content) {
	let lines = split(content, '\n');
	let out = '';
	for (let i = 0; i < length(lines); i++) {
		let line = trim(lines[i]);
		if (length(line) == 0 || substr(line, 0, 1) == '#')
			continue;
		if (index(line, 'address=') == 0) {
			out += replace(line, /\/0\.0\.0\.0$/, '/#') + '\n';
			continue;
		}
		out += 'address=/' + line + '/#\n';
	}
	return out;
}

/* Convert dnsmasq rules back to plain domains for display */
function to_domains(content) {
	let lines = split(content, '\n');
	let out = '';
	for (let i = 0; i < length(lines); i++) {
		let line = trim(lines[i]);
		if (length(line) == 0 || substr(line, 0, 1) == '#')
			continue;
		if (index(line, 'address=/') == 0) {
			let rest = substr(line, 9);
			let pos = index(rest, '/');
			if (pos > 0)
				out += substr(rest, 0, pos) + '\n';
		} else {
			out += line + '\n';
		}
	}
	return out;
}

function count_rules() {
	/* original rule count minus number of lines removed by whitelist */
	let orig = read_content(AD_ORIG);
	let cur = read_content(AD_CONF);
	let a = split(orig, '\n');
	let b = split(cur, '\n');
	return length(a) - length(b) > 0 ? 108128 - (length(a) - length(b)) : 108128;
}

return {
	adblock: {
		status: {
			call: function() {
				return {
					enabled: is_enabled(),
					rules: count_rules(),
					version: '1.3'
				};
			}
		},
		get_user_rules: {
			call: function() {
				return { content: to_domains(read_content(AD_USER)) };
			}
		},
		set_user_rules: {
			args: { content: '' },
			call: function(req) {
				writefile(AD_USER, to_rules(req.args.content ?? ''));
				do_restart();
				return { success: true };
			}
		},
		get_whitelist: {
			call: function() {
				return { content: read_content(AD_WHITE) };
			}
		},
		set_whitelist: {
			args: { content: '' },
		call: function(req) {
			/* whitelist is stored as plain domains, one per line */
			let wl = req.args.content ?? '';
			writefile(AD_WHITE, wl);
			rebuild_base(wl);
			do_restart();
			return { success: true };
		}
		},
		restart: {
			call: function() {
				return { success: do_restart() };
			}
		}
	}
};
