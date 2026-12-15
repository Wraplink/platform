package main

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"time"
)

func main() {
	switch os.Args[1] {
	case "sink", "echo":
		serveTCP()
	case "http-origin":
		serveHTTP()
	case "route-origin", "udp-echo":
		echo := os.Args[1] == "udp-echo"
		if !echo {
			go serveTCP()
		}
		conn, err := net.ListenPacket("udp", os.Args[2])
		if err != nil {
			panic(err)
		}
		defer conn.Close()
		buf := make([]byte, 2048)
		for {
			n, peer, err := conn.ReadFrom(buf)
			if err != nil {
				panic(err)
			}
			fmt.Printf("udp_received=%d\n", n)
			if echo {
				if _, err := conn.WriteTo(buf[:n], peer); err != nil {
					panic(err)
				}
			}
		}
	default:
		network := "tcp"
		if os.Args[1] == "udp" {
			network = "udp"
		}
		conn, err := net.DialTimeout(network, os.Args[2], 4*time.Second)
		if err != nil {
			panic(err)
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
		if os.Args[1] == "sni" {
			body, err := os.ReadFile(os.Args[3])
			if err != nil {
				panic(err)
			}
			if _, err := conn.Write(body); err != nil {
				panic(err)
			}
			if len(os.Args) > 4 && os.Args[4] == "echo" {
				reply := make([]byte, len(body))
				if _, err := io.ReadFull(conn, reply); err != nil || !bytes.Equal(body, reply) {
					panic("SNI echo mismatch")
				}
			} else {
				_, _ = io.Copy(io.Discard, conn)
			}
		} else {
			block, times := bytes.Repeat([]byte("x"), 8192), 1024
			if network == "udp" {
				block, times = block[:1000], 6000
			}
			for i := 0; i < times; i++ {
				if _, err := conn.Write(block); err != nil {
					break
				}
				if network == "udp" {
					time.Sleep(250 * time.Microsecond)
				}
			}
		}
	}
}

func serveHTTP() {
	listener, err := net.Listen("tcp", os.Args[2])
	if err != nil {
		panic(err)
	}
	for {
		conn, err := listener.Accept()
		if err != nil {
			panic(err)
		}
		func() {
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
			var wire bytes.Buffer
			request, err := http.ReadRequest(bufio.NewReader(io.TeeReader(conn, &wire)))
			if err != nil {
				panic(err)
			}
			defer request.Body.Close()
			body, err := io.ReadAll(request.Body)
			if err != nil || request.Method != "POST" || request.URL.Path != "/accounting" || string(body) != "meter this HTTP request" {
				panic("unexpected HTTP accounting request")
			}
			fmt.Printf("http_received=%d\n", wire.Len())
			const reply = "meter this HTTP response"
			if _, err := fmt.Fprintf(conn, "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s", len(reply), reply); err != nil {
				panic(err)
			}
		}()
	}
}

func serveTCP() {
	listener, err := net.Listen("tcp", os.Args[2])
	if err != nil {
		panic(err)
	}
	for {
		conn, err := listener.Accept()
		if err != nil {
			panic(err)
		}
		go func() {
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(12 * time.Second))
			if os.Args[1] == "route-origin" {
				buf := make([]byte, 65536)
				for {
					n, err := conn.Read(buf)
					if n > 0 {
						fmt.Printf("tcp_received=%d\n", n)
					}
					if err != nil {
						break
					}
				}
			} else {
				var dst io.Writer = io.Discard
				if os.Args[1] == "echo" {
					dst = conn
				}
				n, _ := io.Copy(dst, conn)
				fmt.Printf("tcp_received=%d\n", n)
			}
		}()
	}
}
