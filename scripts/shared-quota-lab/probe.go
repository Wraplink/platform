package main

import (
	"bytes"
	"fmt"
	"io"
	"net"
	"os"
	"time"
)

func main() {
	switch os.Args[1] {
	case "sink", "echo":
		serveTCP()
	case "route-origin":
		go serveTCP()
		conn, err := net.ListenPacket("udp4", "198.19.0.2:47891")
		if err != nil {
			panic(err)
		}
		defer conn.Close()
		buf := make([]byte, 2048)
		for {
			n, _, err := conn.ReadFrom(buf)
			if err != nil {
				panic(err)
			}
			fmt.Printf("udp_received=%d\n", n)
		}
	default:
		network := "tcp4"
		if os.Args[1] == "udp" {
			network = "udp4"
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
			if network == "udp4" {
				block, times = block[:1000], 6000
			}
			for i := 0; i < times; i++ {
				if _, err := conn.Write(block); err != nil {
					break
				}
				if network == "udp4" {
					time.Sleep(250 * time.Microsecond)
				}
			}
		}
	}
}

func serveTCP() {
	listener, err := net.Listen("tcp4", os.Args[2])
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
