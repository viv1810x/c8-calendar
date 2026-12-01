package main

import (
	"bytes"
	"encoding/xml"
	"io"
	"strconv"
	"strings"
)

// Tiny namespace-aware XML tree, enough for WebDAV multistatus responses.
type xnode struct {
	local string
	attrs map[string]string
	kids  []*xnode
	body  string
}

func (n *xnode) child(local string) *xnode {
	if n == nil {
		return nil
	}
	for _, k := range n.kids {
		if k.local == local {
			return k
		}
	}
	return nil
}
func (n *xnode) find(local string) *xnode {
	if n == nil {
		return nil
	}
	if n.local == local {
		return n
	}
	for _, k := range n.kids {
		if f := k.find(local); f != nil {
			return f
		}
	}
	return nil
}
func (n *xnode) children() []*xnode {
	if n == nil {
		return nil
	}
	return n.kids
}
func (n *xnode) text() string {
	if n == nil {
		return ""
	}
	return n.body
}
func (n *xnode) attr(k string) string {
	if n == nil {
		return ""
	}
	return n.attrs[k]
}

func parseXMLTree(data []byte) *xnode {
	d := xml.NewDecoder(bytes.NewReader(data))
	d.Strict = false
	var root *xnode
	var stack []*xnode
	for {
		tok, err := d.Token()
		if err == io.EOF || err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			n := &xnode{local: t.Name.Local, attrs: map[string]string{}}
			for _, a := range t.Attr {
				n.attrs[a.Name.Local] = a.Value
			}
			if len(stack) > 0 {
				p := stack[len(stack)-1]
				p.kids = append(p.kids, n)
			} else {
				root = n
			}
			stack = append(stack, n)
		case xml.EndElement:
			if len(stack) > 0 {
				stack = stack[:len(stack)-1]
			}
		case xml.CharData:
			if len(stack) > 0 {
				stack[len(stack)-1].body += string(t)
			}
		}
	}
	return root
}

// davResponse is one <response>: its href plus the properties that came back 200 OK.
type davResponse struct {
	Href  string
	props map[string]*xnode
}

func (r davResponse) prop(local string) *xnode { return r.props[local] }

func parseMultistatus(data []byte) []davResponse {
	root := parseXMLTree(data)
	if root == nil || root.local != "multistatus" {
		return nil
	}
	var out []davResponse
	for _, r := range root.kids {
		if r.local != "response" {
			continue
		}
		href := strings.TrimSpace(r.child("href").text())
		if href == "" {
			continue
		}
		props := map[string]*xnode{}
		for _, ps := range r.kids {
			if ps.local != "propstat" {
				continue
			}
			code := 200
			if st := ps.child("status"); st != nil {
				if f := strings.Fields(st.text()); len(f) >= 2 {
					code, _ = strconv.Atoi(f[1])
				}
			}
			if code != 200 {
				continue
			}
			for _, p := range ps.child("prop").children() {
				props[p.local] = p
			}
		}
		out = append(out, davResponse{Href: href, props: props})
	}
	return out
}
