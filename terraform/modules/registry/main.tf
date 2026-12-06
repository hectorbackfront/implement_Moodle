# TODO: Para mais serviços, transforme repository_name em lista e use for_each
#
# Registro de imagens dos microserviços do Moodle (Aula 13)

resource "aws_ecr_repository" "this" {
  name                 = var.repository_name
  image_tag_mutability = "IMMUTABLE" # uma tag = uma versão; rollback confiável
  force_delete         = true        # Learner Lab: permite terraform destroy com imagens dentro

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = var.repository_name
  }
}

# Mantém só as últimas imagens: o suficiente para rollback sem acumular custo
resource "aws_ecr_lifecycle_policy" "this" {
  repository = aws_ecr_repository.this.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Manter as ${var.keep_last_images} imagens mais recentes"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = var.keep_last_images
      }
      action = { type = "expire" }
    }]
  })
}
