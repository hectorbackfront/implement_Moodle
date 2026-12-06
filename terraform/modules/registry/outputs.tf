# TODO: Exponha o ARN se outro módulo precisar dar permissão de pull

output "repository_url" {
  description = "URL do repositório ECR (use como prefixo da imagem)"
  value       = aws_ecr_repository.this.repository_url
}
